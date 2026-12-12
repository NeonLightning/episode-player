"""Small config editor served only on the secured setup access point."""
import html
import ipaddress
import os
import subprocess
import tempfile
from urllib.parse import parse_qs
from episode_player_config import CONFIG, load_config

EDITABLE=("ssid","pass","ap_ssid","ap_pass","display_ip","playpause","next","prev","random","newshow","allshows","folderpicker","sidebars")
GPIO=("playpause","next","prev","random","newshow","allshows","folderpicker")
LABELS={
 "ssid":"Home Wi-Fi SSID","pass":"Home Wi-Fi password",
 "ap_ssid":"Setup access point SSID","ap_pass":"Setup access point password",
 "display_ip":"Display current LAN or setup AP IP (true/false)",
 "playpause":"Pause / play GPIO (BCM)","next":"Next GPIO (BCM)",
 "prev":"Previous GPIO (BCM)","random":"Random GPIO (BCM)",
 "newshow":"New show GPIO (BCM)","allshows":"All shows GPIO (BCM)",
 "folderpicker":"Folder picker GPIO (BCM)","sidebars":"4:3 sidebars",
}
PASSWORDS={"pass","ap_pass"}


def start(status, body, extra=()):
    payload=body.encode("utf-8")
    headers=[("Content-Type","text/html; charset=utf-8"),("Content-Length",str(len(payload))),
             ("Cache-Control","no-store"),("X-Content-Type-Options","nosniff"),
             ("Content-Security-Policy","default-src 'none'; style-src 'unsafe-inline'; form-action 'self'; base-uri 'none'")]
    headers.extend(extra)
    status_text={200:"200 OK",400:"400 Bad Request",403:"403 Forbidden",500:"500 Internal Server Error",503:"503 Service Unavailable"}[status]
    return status_text,headers,payload

def page(message="", values=None, status=200):
    values=values or load_config()
    fields=[]
    for key in EDITABLE:
        default="false" if key=="display_ip" else ""
        value=html.escape(str(values.get(key,default)),quote=True)
        typ="password" if key in PASSWORDS else "text"
        fields.append(f'<label>{html.escape(LABELS[key])}<input name="{key}" type="{typ}" value="{value}" autocomplete="off"></label>')
    note=html.escape(message)
    body=f"""<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Episode Player settings</title><style>
body{{font:16px system-ui,sans-serif;max-width:650px;margin:2em auto;padding:0 1em;background:#111;color:#eee}}
h1{{font-size:1.5em}}p{{line-height:1.5}}form{{display:grid;gap:.8em}}label{{display:grid;gap:.3em}}
input{{font:inherit;padding:.65em;border-radius:.3em;border:1px solid #777;background:#222;color:#fff}}
button{{font:inherit;padding:.8em;border:0;border-radius:.3em;background:#3984ff;color:white}}
.notice{{padding:.8em;background:#26374b;border-radius:.3em}}small{{color:#bbb}}
</style><h1>Episode Player settings</h1>
<p class="notice">{note}</p>
<p>Available on your private local network. Saving home Wi-Fi may turn off the fallback access point after the Pi connects.</p>
<form method="post" action="/save">{"".join(fields)}<button type="submit">Save settings</button></form>
<p><small>GPIO numbers use BCM numbering. Sidebar values: static, #RRGGBB, or an image path.</small></p></html>"""
    return start(status,body)

def validate(values):
    for key in ("ssid","ap_ssid"):
        value=values[key]
        if any(c in value for c in ('"',"\\","\n","\r")):
            return f"{LABELS[key]} contains unsupported characters."
        if len(value.encode("utf-8"))>32:
            return f"{LABELS[key]} must be 32 bytes or less."
    display=values["display_ip"].lower()
    if display not in ("true","false","yes","no","1","0","on","off"):
        return "Display IP must be true or false."
    values["display_ip"]="true" if display in ("true","yes","1","on") else "false"
    ssid,password=values["ssid"],values["pass"]
    if bool(ssid)!=bool(password):
        return "Enter both home Wi-Fi fields, or leave both empty."
    if password and not (8<=len(password)<=63 or (len(password)==64 and all(c in "0123456789abcdefABCDEF" for c in password))):
        return "Home Wi-Fi password must be 8–63 characters (or a 64-character hexadecimal key)."
    if not values["ap_ssid"]:
        return "Setup access point SSID cannot be empty."
    if any(c in values["ap_pass"] for c in ('"',"\\","\n","\r")) or not 8<=len(values["ap_pass"])<=63:
        return "Setup access point password must be 8–63 characters and cannot contain quotes or backslashes."
    pins=[]
    for key in GPIO:
        value=values[key]
        if not value.isdigit() or not 0<=int(value)<=27:
            return f"{LABELS[key]} must be a BCM number from 0 to 27."
        pins.append(int(value))
    if len(set(pins))!=len(pins):
        return "Each GPIO action must use a different BCM pin."
    sidebar=values["sidebars"]
    if any(c in sidebar for c in ('"',"\\","\n","\r")):
        return "Sidebar setting contains unsupported characters."
    if sidebar not in ("static",) and not (len(sidebar)==7 and sidebar[0]=="#" and all(c in "0123456789abcdefABCDEF" for c in sidebar[1:])) and not sidebar:
        return "Sidebar setting must be static, a #RRGGBB color, or an image path."
    return None

def write_values(values):
    try:
        old=CONFIG.read_text(encoding="utf-8-sig").splitlines()
    except OSError as exc:
        raise RuntimeError("Cannot read the boot settings file.") from exc
    replaced=set()
    output=[]
    for line in old:
        stripped=line.strip()
        if "=" in stripped and not stripped.startswith(("#",";")):
            key=stripped.split("=",1)[0].strip().lower()
            if key in values:
                output.append(f'{key}="{values[key]}"')
                replaced.add(key)
                continue
        output.append(line)
    for key in EDITABLE:
        if key not in replaced:
            output.append(f'{key}="{values[key]}"')
    fd,name=tempfile.mkstemp(prefix=".episode-player-config-",dir=str(CONFIG.parent))
    try:
        with os.fdopen(fd,"w",encoding="utf-8",newline="\n") as out:
            out.write("\n".join(output)+"\n")
            out.flush()
            os.fsync(out.fileno())
        os.replace(name,CONFIG)
    finally:
        try: os.unlink(name)
        except FileNotFoundError: pass

def application(environ,start_response):
    try:
        remote=ipaddress.ip_address(environ.get("REMOTE_ADDR",""))
    except ValueError:
        status,headers,body=start(403,"Forbidden")
        start_response(status,headers); return [body]
    if not (remote.is_private or remote.is_loopback):
        status,headers,body=start(403,"Open this page while connected to the Episode Player setup access point.")
        start_response(status,headers); return [body]
    if environ.get("REQUEST_METHOD")=="GET":
        status,headers,body=page("Change settings, then press Save.")
        start_response(status,headers); return [body]
    if environ.get("REQUEST_METHOD")!="POST" or environ.get("PATH_INFO")!="/save":
        status,headers,body=start(400,"Unsupported request.")
        start_response(status,headers); return [body]
    try:
        length=min(int(environ.get("CONTENT_LENGTH") or 0),16384)
        form=parse_qs(environ["wsgi.input"].read(length).decode("utf-8"),keep_blank_values=True)
        values={key:form.get(key,[""])[0].strip() for key in EDITABLE}
        error=validate(values)
        if error:
            status,headers,body=page(error,values,400)
            start_response(status,headers); return [body]
        old=load_config()
        network_changed=any(old.get(key,"")!=values[key] for key in ("ssid","pass","ap_ssid","ap_pass"))
        write_values(values)
        if network_changed:
            result=subprocess.run(["/usr/bin/sudo","-n","/usr/local/sbin/episode-player-network"],capture_output=True,text=True,timeout=45)
            if result.returncode:
                status,headers,body=page("Settings were saved, but NetworkManager could not apply them. The fallback access point will retry.",values,503)
                start_response(status,headers); return [body]
        text="Settings saved. Restart Episode Player after changing GPIO assignments."
        if network_changed:
            if result.stdout.strip()=="client-connected":
                text="Settings saved. The Pi reconnected to the configured Wi-Fi network. The setup access point will turn off; reopen this page using the Pi's address on that network."
            elif result.stdout.strip()=="fallback-ap":
                text="Settings saved, but the Pi could not connect to that Wi-Fi network. The setup access point is available so you can correct the settings."
            else:
                text="Settings saved and a Wi-Fi reconnect was attempted. Check the connection or use the setup access point if the page becomes unavailable."
        status,headers,body=page(text,values)
        start_response(status,headers); return [body]
    except (ValueError,UnicodeError,RuntimeError,subprocess.TimeoutExpired,OSError):
        status,headers,body=start(500,"Could not save settings. Check that the boot partition is mounted and writable.")
        start_response(status,headers); return [body]

def main():
    from waitress import serve
    serve(application,host="0.0.0.0",port=8080,threads=2,connection_limit=12,channel_timeout=30,expose_tracebacks=False)

if __name__=="__main__":
    main()
