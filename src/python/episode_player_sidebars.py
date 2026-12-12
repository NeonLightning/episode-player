"""Draw 4:3 pillarbox decorations and the full-screen browser through persistent mpv overlays."""
import json
import os
import re
import socket
import time
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont, ImageOps

class SidebarManager:
    def __init__(self,socket_path,runtime,load_config):
        self.socket_path=str(socket_path)
        self.runtime=Path(runtime)
        self.load_config=load_config
        self.client=None
        self.buffer=b""
        self.request_id=0
        self.signature=None
        self.next_check=0.0
        self.next_message_check=0.0
        self.last_error=None
        self.message_path=self.runtime/"sidebar-message.json"
        self.message_signature=None
        self.message_overlay=False
        self.message_above_bars=False
        self.bars_added=False
        self.message_image=self.runtime/"sidebar-message.bgra"
        self.browser_path=self.runtime/"browser.json"
        self.browser_signature=None
        self.browser_overlay=False
        self.browser_image=self.runtime/"browser.bgra"
        self.help_path=self.runtime/"hotkey-help.json"
        self.help_signature=None
        self.help_overlay=False
        self.help_image=self.runtime/"hotkey-help.bgra"
        self.paths=(self.runtime/"sidebar-left.bgra",self.runtime/"sidebar-right.bgra")
        self.static_frames=[]
        self.static_frame_index=0
        self.static_geometry=None
        self.static_frame_limit=24

    def _request(self,command):
        if self.client is None:
            self.client=socket.socket(socket.AF_UNIX,socket.SOCK_STREAM)
            self.client.settimeout(1.5)
            self.client.connect(self.socket_path)
        self.request_id+=1
        rid=self.request_id
        self.client.sendall((json.dumps({"command":command,"request_id":rid})+"\n").encode())
        while True:
            while b"\n" not in self.buffer:
                data=self.client.recv(65536)
                if not data: raise OSError("mpv overlay connection closed")
                self.buffer+=data
            line,self.buffer=self.buffer.split(b"\n",1)
            response=json.loads(line)
            if response.get("request_id")!=rid: continue
            if response.get("error")!="success":
                raise RuntimeError(f"mpv overlay command failed: {response.get('error')}")
            return response.get("data")

    def _disconnect(self):
        if self.client is not None:
            self.client.close()
            self.client=None
        self.signature=None
        self.browser_signature=None
        self.buffer=b""

    def _clear_static_cache(self):
        for left,right in self.static_frames:
            left.unlink(missing_ok=True)
            right.unlink(missing_ok=True)
        self.static_frames=[]
        self.static_frame_index=0
        self.static_geometry=None

    def _remove(self):
        # Overlay state can outlive an IPC connection, so always clear both IDs.
        if self.static_frames:
            self._clear_static_cache()
        for overlay_id in (60,61):
            self._request(["overlay-remove",overlay_id])
        self.signature=None
        self.bars_added=False
        self.message_above_bars=False

    def _sync_message(self,width,height,force=False):
        try:
            payload=json.loads(self.message_path.read_text(encoding="utf-8"))
            text=str(payload.get("text",""))
            expires=float(payload.get("expires",0))
            if expires<=time.time():
                text=""
        except (OSError,ValueError,TypeError,AttributeError):
            text=""
            expires=0.0
        signature=(text,expires,width,height)
        if signature==self.message_signature and (not force or self.message_above_bars):
            return
        self.message_signature=signature
        if not text or width<1 or height<1:
            if self.message_overlay:
                self._request(["overlay-remove",62])
                self.message_overlay=False
                self.message_above_bars=False
            return
        canvas=Image.new("RGBA",(width,height),(0,0,0,0))
        draw=ImageDraw.Draw(canvas)
        font_size=max(20,int(height*0.052))
        try:
            font=ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",font_size)
        except OSError:
            font=ImageFont.load_default(size=font_size)
        stroke=max(2,font_size//14)
        max_width=int(width*0.92)
        words=text.split()
        lines=[]
        line=""
        for word in words:
            candidate=(line+" "+word).strip()
            if line and draw.textbbox((0,0),candidate,font=font,stroke_width=stroke)[2]>max_width:
                lines.append(line)
                line=word
            else:
                line=candidate
        if line: lines.append(line)
        rendered="\n".join(lines)
        bbox=draw.multiline_textbbox((0,0),rendered,font=font,spacing=4,align="center",stroke_width=stroke)
        text_width=bbox[2]-bbox[0]
        x=(width-text_width)//2-bbox[0]
        y=max(8,round(height*0.025))-bbox[1]
        draw.multiline_text((x,y),rendered,font=font,fill=(255,255,255,255),spacing=4,align="center",stroke_width=stroke,stroke_fill=(0,0,0,255))
        self.message_image.write_bytes(canvas.tobytes("raw","BGRA"))
        self._request(["overlay-add",62,0,0,str(self.message_image),0,"bgra",width,height,width*4])
        self.message_overlay=True
        self.message_above_bars=self.bars_added

    def _browser_font(self,size,bold=False):
        candidates=(
            "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf" if bold else "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
            "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
        )
        for candidate in candidates:
            try:
                return ImageFont.truetype(candidate,size)
            except OSError:
                pass
        return ImageFont.load_default(size=size)

    @staticmethod
    def _fit_text(draw,text,font,max_width):
        text=str(text)
        if draw.textbbox((0,0),text,font=font)[2]<=max_width:
            return text
        suffix="..."
        while text and draw.textbbox((0,0),text+suffix,font=font)[2]>max_width:
            text=text[:-1]
        return text+suffix

    def _sync_browser(self,width,height):
        try:
            payload=json.loads(self.browser_path.read_text(encoding="utf-8"))
        except (OSError,ValueError,TypeError):
            payload={}
        if not payload.get("open") or width<1 or height<1:
            if self.browser_overlay:
                self._request(["overlay-remove",63])
                self.browser_overlay=False
            self.browser_signature=None
            return
        signature=(json.dumps(payload,sort_keys=True,separators=(",",":")),width,height)
        if signature==self.browser_signature:
            return
        self.browser_signature=signature
        folders=payload.get("folders") or ["/"]
        files=payload.get("files") or []
        folder_index=max(0,min(int(payload.get("folder_index",1))-1,len(folders)-1))
        file_index=max(0,min(int(payload.get("file_index",1))-1,max(0,len(files)-1)))
        folder=str(payload.get("folder",folders[folder_index]))
        focus=str(payload.get("focus","folders"))
        scale=max(0.8,min(width/1360,height/768))
        margin=max(18,int(30*scale))
        header_font=self._browser_font(max(24,int(31*scale)),True)
        section_font=self._browser_font(max(20,int(23*scale)),True)
        row_font=self._browser_font(max(18,int(21*scale)))
        small_font=self._browser_font(max(16,int(17*scale)))
        canvas=Image.new("RGBA",(width,height),(8,13,23,255))
        draw=ImageDraw.Draw(canvas)
        draw.rectangle((0,0,width,max(6,int(7*scale))),fill=(40,210,190,255))
        draw.text((margin,int(22*scale)),"EPISODE PLAYER",font=header_font,fill=(246,249,255,255))
        draw.text((margin,int(65*scale)),"FOLDER AND FILE BROWSER",font=small_font,fill=(139,158,182,255))
        badge="BROWSING"
        badge_box=draw.textbbox((0,0),badge,font=small_font)
        draw.rounded_rectangle((width-margin-(badge_box[2]+26),int(28*scale),width-margin,int(62*scale)),radius=10,fill=(18,50,58,255))
        draw.text((width-margin-badge_box[2]-13,int(34*scale)),badge,font=small_font,fill=(93,235,213,255))
        gap=max(14,int(20*scale))
        top=int(112*scale)
        footer_top=height-int(143*scale)
        bottom=footer_top-gap
        inner_width=width-2*margin-gap
        left_width=int(inner_width*0.39)
        right_width=inner_width-left_width
        left=(margin,top,margin+left_width,bottom)
        right=(left[2]+gap,top,width-margin,bottom)
        panel_fill=(15,23,37,255)
        border=(48,64,82,255)
        active=(55,212,190,255)
        for name,box in (("folders",left),("files",right)):
            is_active=focus==name
            draw.rounded_rectangle(box,radius=16,fill=panel_fill,outline=active if is_active else border,width=3 if is_active else 2)
        head_y=top+int(18*scale)
        folder_heading=f"FOLDERS  {len(folders)}"
        file_heading=self._fit_text(draw,f"FILES IN {folder}  {len(files)}",section_font,right_width-2*margin)
        draw.text((left[0]+int(20*scale),head_y),folder_heading,font=section_font,fill=(237,244,252,255))
        draw.text((right[0]+int(20*scale),head_y),file_heading,font=section_font,fill=(237,244,252,255))
        row_top=top+int(66*scale)
        row_height=max(32,int(42*scale))
        visible=max(1,int((bottom-row_top-int(14*scale))//row_height))
        folder_start=max(0,min(folder_index-visible+1,len(folders)-visible))
        file_start=max(0,min(file_index-visible+1,len(files)-visible))
        def draw_rows(items,selected,start,box,is_active,kind):
            max_text=box[2]-box[0]-int(38*scale)
            for row in range(min(visible,max(0,len(items)-start))):
                index=start+row
                y=row_top+row*row_height
                chosen=index==selected
                if chosen:
                    fill=(24,74,78,255) if is_active else (35,49,63,255)
                    draw.rounded_rectangle((box[0]+int(10*scale),y,box[2]-int(10*scale),y+row_height-int(3*scale)),radius=8,fill=fill)
                    draw.text((box[0]+int(17*scale),y+int(7*scale)),">",font=row_font,fill=(94,240,216,255) if is_active else (151,171,191,255))
                value=str(items[index])
                label="/" if kind=="folder" and value=="/" else (Path(value).name if kind=="file" else value)
                label=self._fit_text(draw,label,row_font,max_text-int(26*scale))
                color=(247,251,255,255) if chosen else (177,192,210,255)
                draw.text((box[0]+int(43*scale),y+int(8*scale)),label,font=row_font,fill=color)
            if not items:
                message="No video files in this folder" if kind=="file" else "No folders"
                draw.text((box[0]+int(22*scale),row_top+int(8*scale)),message,font=small_font,fill=(137,153,174,255))
            elif len(items)>visible:
                count=f"{start+1}-{min(len(items),start+visible)} of {len(items)}"
                draw.text((box[2]-int(18*scale)-draw.textbbox((0,0),count,font=small_font)[2],top+int(22*scale)),count,font=small_font,fill=(137,153,174,255))
        draw_rows(folders,folder_index,folder_start,left,focus=="folders","folder")
        draw_rows(files,file_index,file_start,right,focus=="files","file")
        footer=(margin,footer_top,width-margin,height-margin)
        draw.rounded_rectangle(footer,radius=14,fill=(14,22,35,255),outline=border,width=2)
        draw.text((margin+int(20*scale),footer_top+int(20*scale)),"BROWSER CONTROLS",font=self._browser_font(max(17,int(18*scale)),True),fill=(88,228,206,255))
        hint=("UP/DOWN browse folders   RIGHT open files   LEFT play folder   ESC close"
              if focus=="folders" else
              "UP/DOWN browse files   LEFT folders   RIGHT play video   ESC close")
        hint=self._fit_text(draw,hint,small_font,width-2*margin-int(40*scale))
        draw.text((margin+int(20*scale),footer_top+int(58*scale)),hint,font=small_font,fill=(210,220,233,255))
        self.browser_image.write_bytes(canvas.tobytes("raw","BGRA"))
        self._request(["overlay-add",63,0,0,str(self.browser_image),0,"bgra",width,height,width*4])
        self.browser_overlay=True

    def _sync_help(self,width,height):
        if width<1 or height<1:
            return
        try:
            stat=self.help_path.stat()
            signature=(stat.st_mtime_ns,stat.st_size,width,height)
        except OSError:
            signature=(None,width,height)
        if signature==self.help_signature:
            return
        self.help_signature=signature
        try:
            payload=json.loads(self.help_path.read_text(encoding="utf-8"))
        except (OSError,ValueError,TypeError):
            payload={}
        if not payload.get("visible"):
            if self.help_overlay:
                self._request(["overlay-remove",59])
                self.help_overlay=False
            return
        size=512
        canvas=Image.new("RGBA",(size,size),(8,14,25,255))
        draw=ImageDraw.Draw(canvas)
        draw.rounded_rectangle((3,3,size-4,size-4),radius=18,fill=(8,14,25,255),outline=(55,212,190,255),width=3)
        title_font=self._browser_font(28,True)
        font=self._browser_font(21)
        small_font=self._browser_font(17)
        draw.text((22,20),"EPISODE PLAYER HOTKEYS",font=title_font,fill=(247,251,255,255))
        draw.text((22,72),"KEY",font=small_font,fill=(88,228,206,255))
        draw.text((126,72),"GPIO",font=small_font,fill=(88,228,206,255))
        draw.text((222,72),"ACTION",font=small_font,fill=(88,228,206,255))
        y=110
        for item in payload.get("bindings") or []:
            draw.text((22,y),str(item.get("key","")),font=font,fill=(247,251,255,255))
            draw.text((126,y),str(item.get("gpio","")),font=font,fill=(210,220,233,255))
            action=self._fit_text(draw,str(item.get("action","")),font,size-244)
            draw.text((222,y),action,font=font,fill=(210,220,233,255))
            y+=44
        draw.text((22,472),"Press h to close",font=small_font,fill=(139,158,182,255))
        self.help_image.write_bytes(canvas.tobytes("raw","BGRA"))
        x=(width-size)//2
        y=(height-size)//2
        self._request(["overlay-add",59,x,y,str(self.help_image),0,"bgra",size,size,size*4])
        self.help_overlay=True

    def _spec(self):
        value=self.load_config().get("sidebars","#000000").strip()
        if value.lower()=="static": return ("static",None)
        if re.fullmatch(r"#[0-9a-fA-F]{6}",value):
            return ("color",value.upper())
        if value:
            path=Path(value).expanduser()
            if not path.is_absolute():
                path=Path("/boot/firmware/episode-player")/path
            return ("image",path)
        return ("color","#000000")

    def _render(self,kind,value,width,height,left_width,right_width):
        if kind=="image":
            with Image.open(value) as source:
                background=ImageOps.fit(source.convert("RGBA"),(width,height),method=Image.Resampling.LANCZOS)
            left=background.crop((0,0,left_width,height))
            right=background.crop((width-right_width,0,width,height))
            return left.tobytes("raw","BGRA"),right.tobytes("raw","BGRA")
        if kind=="color":
            red,green,blue=(int(value[i:i+2],16) for i in (1,3,5))
            pixel=bytes((blue,green,red,255))
            return pixel*(left_width*height),pixel*(right_width*height)
        def snow(bar_width):
            gray=Image.frombytes("L",(bar_width,height),os.urandom(bar_width*height))
            # Square the samples: half of the pixels land below gray 64.
            gray=gray.point(lambda value:(value*value)//255)
            return gray.convert("RGBA").tobytes("raw","BGRA")
        return snow(left_width),snow(right_width)

    def tick(self,now):
        try:
            if now>=self.next_message_check:
                display=self._request(["get_property","osd-dimensions"])
                if isinstance(display,dict):
                    width=int(display.get("w",0)); height=int(display.get("h",0))
                    self._sync_message(width,height)
                    self._sync_browser(width,height)
                    self._sync_help(width,height)
                self.next_message_check=now+0.1
            if self.browser_overlay or now<self.next_check: return
            kind,value=self._spec()
            video=self._request(["get_property","video-params"])
            display=self._request(["get_property","osd-dimensions"])
            self.next_check=now+((1.0/15.0) if kind=="static" else 1.0)
            if not isinstance(video,dict) or not isinstance(display,dict):
                self._remove()
                return
            width=int(display.get("w",0))
            height=int(display.get("h",0))
            display_aspect=float(display.get("aspect",width/height if height else 0))
            video_aspect=float(video.get("aspect",0))
            if video_aspect<=0:
                video_width=float(video.get("dw",video.get("w",0)))
                video_height=float(video.get("dh",video.get("h",0)))
                pixel_aspect=float(video.get("par",1))
                if video_height>0:
                    video_aspect=video_width*pixel_aspect/video_height
            if (width<1 or height<1 or display_aspect<1.5
                    or video_aspect<1.20 or video_aspect>1.48
                    or display_aspect<=video_aspect):
                self._remove()
                return
            content_width=int(round(height*video_aspect))
            left_width=(width-content_width)//2
            right_width=width-content_width-left_width
            if left_width<1 or right_width<1:
                self._remove()
                return
            stamp=None
            if kind=="image":
                stamp=value.stat().st_mtime_ns
            signature=(kind,str(value),stamp,width,height,left_width,right_width)
            if kind=="static":
                if signature!=self.static_geometry:
                    self._clear_static_cache()
                    self.static_geometry=signature
                if len(self.static_frames)<self.static_frame_limit:
                    left,right=self._render(kind,value,width,height,left_width,right_width)
                    index=len(self.static_frames)
                    paths=(
                        self.runtime/f"sidebar-static-{index:02d}-left.bgra",
                        self.runtime/f"sidebar-static-{index:02d}-right.bgra",
                    )
                    paths[0].write_bytes(left)
                    paths[1].write_bytes(right)
                    self.static_frames.append(paths)
                    selected=paths
                else:
                    selected=self.static_frames[self.static_frame_index]
                    self.static_frame_index=(self.static_frame_index+1)%len(self.static_frames)
            else:
                if signature==self.signature: return
                if self.static_frames:
                    self._clear_static_cache()
                left,right=self._render(kind,value,width,height,left_width,right_width)
                for path,data in zip(self.paths,(left,right)):
                    path.write_bytes(data)
                selected=self.paths
            self._request(["overlay-add",60,0,0,str(selected[0]),0,"bgra",left_width,height,left_width*4])
            self._request(["overlay-add",61,width-right_width,0,str(selected[1]),0,"bgra",right_width,height,right_width*4])
            self.signature=signature
            self.bars_added=True
            # Add the message after the bars once to keep it in front of them.
            if self.message_overlay and not self.message_above_bars:
                self._sync_message(width,height,force=True)
            self.last_error=None
        except (OSError,ValueError,RuntimeError,OverflowError) as exc:
            message=f"Sidebar overlay unavailable: {type(exc).__name__}: {exc}"
            if message!=self.last_error:
                self.last_error=message
            self._disconnect()
            self.next_check=now+2.0

    def close(self):
        try:
            self._remove()
            if self.message_overlay: self._request(["overlay-remove",62])
            if self.browser_overlay: self._request(["overlay-remove",63])
            if self.help_overlay: self._request(["overlay-remove",59])
        except (OSError,RuntimeError): pass
        self._disconnect()
        self._clear_static_cache()
        for path in (*self.paths,self.message_image,self.browser_image,self.help_image):
            path.unlink(missing_ok=True)

