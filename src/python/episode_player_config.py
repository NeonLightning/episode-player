"""Read the Windows-editable episode player config from the FAT boot partition."""
from pathlib import Path

CONFIG=Path("/boot/episode-player/config.txt")

def load_config():
    values={}
    try:
        lines=CONFIG.read_text(encoding="utf-8-sig").splitlines()
    except (OSError,UnicodeError):
        return values
    for raw in lines:
        line=raw.strip()
        if not line or line.startswith(("#",";")) or "=" not in line:
            continue
        key,value=line.split("=",1)
        key=key.strip().lower()
        value=value.strip()
        if len(value)>=2 and value[0]==value[-1] and value[0] in ("'",'"'):
            value=value[1:-1]
        if key:
            values[key]=value
    return values

