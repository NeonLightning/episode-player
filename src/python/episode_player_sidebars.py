"""Draw 4:3 pillarbox decorations through a persistent mpv overlay client."""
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
        self.paths=(self.runtime/"sidebar-left.bgra",self.runtime/"sidebar-right.bgra")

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
        self.buffer=b""

    def _remove(self):
        # Overlay state can outlive an IPC connection, so always clear both IDs.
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

    def _spec(self):
        value=self.load_config().get("sidebars","#000000").strip()
        if value.lower()=="static": return ("static",None)
        if re.fullmatch(r"#[0-9a-fA-F]{6}",value):
            return ("color",value.upper())
        if value:
            path=Path(value).expanduser()
            if not path.is_absolute():
                path=Path("/boot/episode-player")/path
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
                    self._sync_message(int(display.get("w",0)),int(display.get("h",0)))
                self.next_message_check=now+0.1
            if now<self.next_check: return
            kind,value=self._spec()
            self.next_check=now+((1.0/15.0) if kind=="static" else 1.0)
            video=self._request(["get_property","video-params"])
            display=self._request(["get_property","osd-dimensions"])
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
            if kind!="static" and signature==self.signature: return
            left,right=self._render(kind,value,width,height,left_width,right_width)
            for path,data in zip(self.paths,(left,right)):
                path.write_bytes(data)
            self._request(["overlay-add",60,0,0,str(self.paths[0]),0,"bgra",left_width,height,left_width*4])
            self._request(["overlay-add",61,width-right_width,0,str(self.paths[1]),0,"bgra",right_width,height,right_width*4])
            self.signature=signature
            self.bars_added=True
            # Add the message after the bars once to keep it in front of them.
            if self.message_overlay and not self.message_above_bars:
                self._sync_message(width,height,force=True)
            self.last_error=None
        except (OSError,ValueError,RuntimeError,OverflowError) as exc:
            message=f"Sidebar overlay unavailable: {type(exc).__name__}: {exc}"
            if message!=self.last_error:
                print(message,flush=True)
                self.last_error=message
            self._disconnect()
            self.next_check=now+2.0

    def close(self):
        try:
            self._remove()
            if self.message_overlay: self._request(["overlay-remove",62])
        except (OSError,RuntimeError): pass
        self._disconnect()
        for path in (*self.paths,self.message_image):
            path.unlink(missing_ok=True)

