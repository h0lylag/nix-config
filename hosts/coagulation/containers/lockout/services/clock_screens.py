#!/usr/bin/env python3
"""Draws a screen for the clock and sends it once a minute, and at once when another screen is chosen.

The clock says which screen is chosen (/app.json, "mode"). Nothing is sent in the modes "clock" and "image" or for a
name that is not in SCREENS. The ZIP code for the weather is also set on the clock ("location"). Needs resvg and
ImageMagick.

CLOCK_URL   address of the clock, such as http://192.0.2.1
FONT_FILE   Inter.ttc
STATE_DIR   keeps the last weather
"""
import json
import os
import re
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request
import uuid
import socket
from datetime import date, datetime
from html import escape
from pathlib import Path
from zoneinfo import ZoneInfo

CLOCK = os.environ.get("CLOCK_URL", "")
FONT = os.environ.get("FONT_FILE", "")
STATE = Path(os.environ.get("STATE_DIR", "."))
PLACES = "https://geocoding-api.open-meteo.com/v1/search?countryCode=US&count=10&name="
WEATHER = ("https://api.open-meteo.com/v1/forecast?current=temperature_2m,weather_code,is_day"
           "&hourly=temperature_2m,weather_code,is_day"
           "&daily=weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max"
           "&temperature_unit=fahrenheit&timezone=auto&forecast_days=6")
WEATHER_FRESH, WEATHER_USABLE = 15 * 60, 3 * 3600  # Seconds
SERVICES = [("Jellyfin", "10.1.1.11", 8096), ("Seerr", "10.1.1.11", 5055), ("Tunarr", "10.1.1.11", 8000),
            ("AdGuard", "10.1.1.8", 3000), ("qBittorrent", "10.1.1.12", 8040)]
DOWNLOADS = ("10.1.1.12", (8040, 8041, 8042, 8043, 8044, 8050))
SHOW = 300          # Seconds until the clock face returns when no picture comes
MAX_SIZE = 12 * 1024
QUALITIES = (75, 60, 45)
POLL = 5            # Seconds between looks at the chosen screen
TOO_BIG_PAUSE = 3600  # A picture that does not fit in memory wears out the flash


KIND = {0: ("Clear", "clear"), 1: ("Fair", "clear"), 2: ("Some cloud", "partly"), 3: ("Cloudy", "cloud"),
        45: ("Fog", "fog"), 48: ("Icy fog", "fog"), 51: ("Drizzle", "rain"), 53: ("Drizzle", "rain"),
        55: ("Drizzle", "rain"), 56: ("Icy rain", "rain"), 57: ("Icy rain", "rain"), 61: ("Light rain", "rain"),
        63: ("Rain", "rain"), 65: ("Heavy rain", "rain"), 66: ("Icy rain", "rain"), 67: ("Icy rain", "rain"),
        71: ("Light snow", "snow"), 73: ("Snow", "snow"), 75: ("Heavy snow", "snow"), 77: ("Snow", "snow"),
        80: ("Showers", "rain"), 81: ("Showers", "rain"), 82: ("Downpour", "rain"), 85: ("Snow", "snow"),
        86: ("Snow", "snow"), 95: ("Storm", "storm"), 96: ("Hail", "storm"), 99: ("Hail", "storm")}
SKY = {("clear", 1): ("#1f6fd6", "#5fb0f2"), ("partly", 1): ("#2b6cb8", "#74a9d6"), ("cloud", 1): ("#44586e", "#71879c"),
       ("clear", 0): ("#0a1030", "#26336e"), ("partly", 0): ("#0d1430", "#2c3a66"), ("cloud", 0): ("#121a2b", "#2f3d55")}

def sky(kind, day):
    if (kind, day) in SKY: return SKY[kind, day]
    return ("#33475e", "#5b7a94") if day else ("#0e1829", "#284058")

CLOUD = "M-15 11a9 9 0 0 1-1-18a13 13 0 0 1 25-3a10.5 10.5 0 0 1 4 21z"
def icon(kind, day, x, y, s):
    sun = '<circle r="8.5" fill="#ffd257"/>' + "".join(
        f'<path d="M0-12.5V-17" stroke="#ffd257" stroke-width="2.6" stroke-linecap="round" transform="rotate({a})"/>' for a in range(0, 360, 45))
    moon = '<path d="M4-13a13.5 13.5 0 1 0 10 18A11.5 11.5 0 0 1 4-13z" fill="#ffe9a8"/>'
    orb = sun if day else moon
    cloud = lambda c="#f1f5fa", dy=0: f'<path transform="translate(0 {dy})" d="{CLOUD}" fill="{c}"/>'
    drops = lambda c: "".join(f'<path d="M{dx} 10l-3 7" stroke="{c}" stroke-width="2.8" stroke-linecap="round"/>' for dx in (-8, 1, 10))
    body = {"clear": orb,
            "partly": f'<g transform="translate(7 -7) scale(.8)">{orb}</g>' + f'<g transform="translate(-2 4) scale(.88)">{cloud()}</g>',
            "cloud": '<g transform="translate(6 -6) scale(.72)">' + cloud("#9fb0c4") + '</g><g transform="translate(-2 3) scale(.92)">' + cloud() + '</g>',
            "rain": cloud("#e3eaf3", -6) + drops("#62b8ff"),
            "snow": cloud("#e3eaf3", -6) + "".join(f'<circle cx="{a}" cy="{b}" r="2.1" fill="#fff"/>' for a, b in ((-9, 11), (0, 16), (9, 11))),
            "storm": cloud("#c9d3e0", -6) + '<path d="M2 3l-7 10h5l-2 8 8-11h-5l3-7z" fill="#ffd257"/>',
            "fog": cloud("#dde5ee", -7) + "".join(f'<path d="M{-a} {b}H{a}" stroke="#c3cfdc" stroke-width="2.6" stroke-linecap="round"/>' for a, b in ((14, 10), (9, 15.5)))}[kind]
    return f'<g transform="translate({x} {y}) scale({s})">{body}</g>'

def weather(d, now):
    c, h, day = d["current"], d["hourly"], d["daily"]
    text, kind = KIND.get(c["weather_code"], ("", "cloud"))
    top, bottom = sky(kind, c["is_day"])
    hour = now.strftime("%I:%M").lstrip("0")
    o = [f'''<svg xmlns="http://www.w3.org/2000/svg" width="240" height="240" font-family="Inter" fill="#fff">
<defs><linearGradient id="s" x2="0" y2="1"><stop stop-color="{top}"/><stop offset="1" stop-color="{bottom}"/></linearGradient></defs>
<rect width="240" height="240" fill="url(#s)"/>
<text x="14" y="25" font-size="15" font-weight="600" opacity=".85">{now:%A}</text>
<text x="226" y="25" font-size="15" font-weight="600" text-anchor="end" opacity=".85">{now:%b} {now.day}</text>
<text x="120" y="92" font-family="Inter Display" font-size="78" font-weight="700" letter-spacing="-2" text-anchor="middle">{hour}</text>''',
         icon(kind, c["is_day"], 36, 137 if kind in ("rain", "snow", "storm", "fog") else 135, 1.2),
         f'<text x="66" y="149" font-family="Inter Display" font-size="{42 if -10 < round(c["temperature_2m"]) < 100 else 35}" font-weight="600" letter-spacing="-1">{round(c["temperature_2m"])}°</text>',
         f'<text x="226" y="131" font-size="15" font-weight="600" text-anchor="end">{text}</text>',
         f'<text x="226" y="150" font-size="14" font-weight="500" text-anchor="end" opacity=".85">H {round(day["temperature_2m_max"][0])}°  L {round(day["temperature_2m_min"][0])}°</text>',
         '<rect x="8" y="169" width="224" height="63" rx="12" fill="#000" opacity=".24"/>']
    nxt = [i for i, t in enumerate(h["time"]) if datetime.fromisoformat(t) > now][1:9:2]
    for n, i in enumerate(nxt):
        x, t = 36 + n * 56, datetime.fromisoformat(h["time"][i])
        k = KIND.get(h["weather_code"][i], ("", "cloud"))[1]
        o += [f'<text x="{x}" y="184" font-size="12" font-weight="600" text-anchor="middle" opacity=".85">{t.strftime("%I").lstrip("0")} {t:%p}</text>',
              icon(k, h["is_day"][i], x, 201, .6),
              f'<text x="{x + 2}" y="227" font-size="14" font-weight="700" text-anchor="middle">{round(h["temperature_2m"][i])}°</text>']
    return "\n".join(o) + "</svg>"

def frame(title, now, top, bottom, body):
    return f'''<svg xmlns="http://www.w3.org/2000/svg" width="240" height="240" font-family="Inter" fill="#fff">
<defs><linearGradient id="s" x2="0" y2="1"><stop stop-color="{top}"/><stop offset="1" stop-color="{bottom}"/></linearGradient>
<linearGradient id="t" gradientUnits="userSpaceOnUse" x1="157" x2="193"><stop stop-color="#6cc3ff"/><stop offset="1" stop-color="#ffc857"/></linearGradient></defs>
<rect width="240" height="240" fill="url(#s)"/>
<text x="14" y="28" font-size="17" font-weight="700">{title}</text>
<text x="226" y="28" font-size="17" font-weight="700" text-anchor="end" opacity=".85">{now.strftime("%I:%M").lstrip("0")}</text>
<rect x="8" y="40" width="224" height="192" rx="12" fill="#000" opacity=".24"/>
{body}</svg>'''

def forecast(d, now):
    day = d["daily"]
    rows = [i for i, t in enumerate(day["time"]) if date.fromisoformat(t) > now.date()][:5]
    lows, highs = day["temperature_2m_min"], day["temperature_2m_max"]
    lo, hi = min(lows[i] for i in rows), max(highs[i] for i in rows)
    span, o = max(hi - lo, 1), []
    for n, i in enumerate(rows):
        y = 59.5 + n * 38.2
        rain = round(day["precipitation_probability_max"][i] or 0)
        a, b = 157 + 36 * (lows[i] - lo) / span, 157 + 36 * (highs[i] - lo) / span
        o += [f'<text x="16" y="{y + 5.5}" font-size="16" font-weight="600">{date.fromisoformat(day["time"][i]):%a}</text>',
              icon(KIND.get(day["weather_code"][i], ("", "cloud"))[1], 1, 70, y, .62),
              f'<text x="121" y="{y + 4.5}" font-size="12" font-weight="600" text-anchor="end" fill="#8fcbff">{rain}%</text>' if rain >= 10 else "",
              f'<text x="152" y="{y + 5.5}" font-size="15" font-weight="500" text-anchor="end" opacity=".8">{round(lows[i])}°</text>',
              f'<rect x="157" y="{y - 2.5}" width="36" height="5" rx="2.5" fill="#fff" opacity=".18"/>',
              f'<rect x="{a:.1f}" y="{y - 2.5}" width="{max(b - a, 5):.1f}" height="5" rx="2.5" fill="url(#t)"/>',
              f'<text x="226" y="{y + 5.5}" font-size="15" font-weight="700" text-anchor="end">{round(highs[i])}°</text>']
    return frame("Forecast", now, "#17305c", "#3f6a9e", "\n".join(o))

def rate(b):
    for unit in ("B/s", "KB/s", "MB/s"):
        if b < 1000 or unit == "MB/s": return f"{b:.1f} {unit}" if unit == "MB/s" else f"{b:.0f} {unit}"
        b /= 1000
def left(s):
    if s >= 8640000: return ""
    return f"{s // 86400}d" if s >= 86400 else f"{s // 3600}h {s % 3600 // 60}m" if s >= 3600 else f"{max(s // 60, 1)} min"

def downloads(torrents, down, up, now):
    """torrents: name, progress (0 to 1), eta in seconds."""
    o = []
    if torrents is None:
        o.append('<text x="120" y="142" font-size="17" font-weight="600" text-anchor="middle">No answer</text>')
    elif not torrents:
        o.append('<circle cx="120" cy="105" r="30" fill="#34c77b"/><path d="M106 106l10 10 19-21" fill="none" stroke="#fff" stroke-width="6" stroke-linecap="round" stroke-linejoin="round"/>'
                 '<text x="120" y="163" font-size="18" font-weight="700" text-anchor="middle">All done</text>')
    for n, t in enumerate(sorted(torrents or [], key=lambda t: -t["progress"])[:3]):
        y = 62 + n * 46
        name = t["name"].replace(".", " ").replace("_", " ")
        name = escape(name if len(name) <= 24 else name[:23].rstrip() + "…")
        p = t["progress"]
        o += [f'<text x="18" y="{y}" font-size="14" font-weight="600">{name}</text>',
              f'<rect x="18" y="{y + 9}" width="142" height="7" rx="3.5" fill="#fff" opacity=".18"/>',
              f'<rect x="18" y="{y + 9}" width="{max(142 * p, 7):.1f}" height="7" rx="3.5" fill="#4ade80"/>',
              f'<text x="222" y="{y + 17}" font-size="13" font-weight="600" text-anchor="end" opacity=".85">{left(t["eta"]) or f"{p:.0%}"}</text>']
    if torrents is not None:
        more = len(torrents) - 3
        if more > 0: o.append(f'<text x="120" y="197" font-size="12" font-weight="600" text-anchor="middle" opacity=".7">and {more} more</text>')
        o += [f'<path d="M22 212v9m-4-4l4 4 4-4" fill="none" stroke="#4ade80" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"/>'
              f'<text x="33" y="222" font-size="15" font-weight="700">{rate(down)}</text>',
              f'<path d="M138 221v-9m-4 4l4-4 4 4" fill="none" stroke="#6cc3ff" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"/>'
              f'<text x="149" y="222" font-size="15" font-weight="700">{rate(up)}</text>']
    return frame("Downloads", now, "#1d2140", "#3a3f73", "\n".join(o))

def fetch(host, ports):
    ts, down, up = [], 0, 0
    def get(port, path):
        with urllib.request.urlopen(f"http://{host}:{port}/api/v2/{path}", timeout=5) as r: return json.load(r)
    try:
        for p in ports:
            ts += [t for t in get(p, "torrents/info?filter=downloading") if not t["state"].startswith(("stopped", "paused"))]
            i = get(p, "transfer/info"); down += i["dl_info_speed"]; up += i["up_info_speed"]
    except (OSError, ValueError): return None, 0, 0
    return ts, down, up


def fetch_json(url):
    with urllib.request.urlopen(url, timeout=10) as r: return json.load(r)

def find_place(code):
    """Latitude and longitude of a ZIP code, or None when there is no such code."""
    for place in fetch_json(PLACES + code).get("results", []):
        if code in place.get("postcodes", []): return place["latitude"], place["longitude"]
    return None

def get_weather(code):
    """The weather, at most 15 minutes old, or up to three hours when the service does not answer. None: no such code."""
    file = STATE / "weather.json"
    try: kept = json.loads(file.read_text())
    except (OSError, ValueError): kept = {}
    if kept.get("code") != code: kept = {"code": code, "time": 0}
    age = time.time() - kept["time"]
    if not 0 <= age < WEATHER_FRESH:
        try:
            place = kept.get("place") or find_place(code)
            kept["place"] = place
            kept["weather"] = place and fetch_json(f"{WEATHER}&latitude={place[0]}&longitude={place[1]}")
            if place: kept["weather"]["daily"]["time"][5]
            kept["time"] = time.time()
            file.with_suffix(".new").write_text(json.dumps(kept))
            file.with_suffix(".new").replace(file)
        except (OSError, ValueError, LookupError) as e:
            if not 0 <= age < WEATHER_USABLE: raise RuntimeError(f"no weather: {e}") from e
    return kept["weather"]

def hint(title, now, line1, line2):
    """The time and why there is no weather."""
    return frame(title, now, "#17305c", "#3f6a9e", icon("partly", 1, 120, 98, 1.9) +
                 f'<text x="120" y="168" font-size="18" font-weight="700" text-anchor="middle">{escape(line1)}</text>'
                 f'<text x="120" y="194" font-size="14" font-weight="500" text-anchor="middle" opacity=".85">{escape(line2)}</text>')

def with_weather(title, draw):
    def screen(now, location):
        if not location: return hint(title, now, "Set your ZIP code", "on the clock's web page")
        data = get_weather(location) if re.fullmatch("[0-9]{5}", location) else None
        if data is None: return hint(title, now, "ZIP code not found", "Check it on the web page")
        return draw(data, datetime.now(ZoneInfo(data["timezone"])).replace(tzinfo=None))
    return screen

def services(now, _location):
    o = []
    for n, (name, host, port) in enumerate(SERVICES):
        try: socket.create_connection((host, port), 2).close(); up = True
        except OSError: up = False
        y = 66 + n * 36
        o += [f'<circle cx="24" cy="{y - 5.5}" r="5" fill="{"#4ade80" if up else "#f87171"}"/>',
              f'<text x="40" y="{y}" font-size="16" font-weight="600">{escape(name)}</text>',
              f'<text x="222" y="{y}" font-size="15" font-weight="600" text-anchor="end" fill="{"#a7f3c5" if up else "#fca5a5"}">{"up" if up else "down"}</text>']
    return frame("Services", now, "#10302f", "#2c5f5a", "\n".join(o))

SCREENS = {
    "weather": with_weather("Weather", weather),
    "forecast": with_weather("Forecast", forecast),
    "services": services,
    "downloads": lambda now, _location: downloads(*fetch(*DOWNLOADS), now),
}

def ask(path):
    return fetch_json(CLOCK + path)

def jpeg(svg, quality):
    with tempfile.TemporaryDirectory() as d:
        (Path(d) / "p.svg").write_text(svg)
        subprocess.run(["resvg", "--skip-system-fonts", "--use-font-file", FONT, "p.svg", "p.png"], cwd=d, check=True, timeout=20)
        subprocess.run(["magick", "p.png", "-strip", "-interlace", "none", "-sampling-factor", "4:2:0",
                        "-quality", str(quality), "p.jpg"], cwd=d, check=True, timeout=20)
        return (Path(d) / "p.jpg").read_bytes()

def upload(picture):
    line = uuid.uuid4().hex
    body = (f'--{line}\r\nContent-Disposition: form-data; name="file"; filename="status.jpg"\r\n'
            f'Content-Type: image/jpeg\r\n\r\n').encode() + picture + f"\r\n--{line}--\r\n".encode()
    request = urllib.request.Request(f"{CLOCK}/doUpload?dir=/image/&show={SHOW}", body,
                                     {"Content-Type": f"multipart/form-data; boundary={line}"})
    with urllib.request.urlopen(request, timeout=15): pass

def send(name, location):
    """False: the picture does not fit in the clock's memory, also not in low quality."""
    svg = SCREENS[name](datetime.now(), location)
    for quality in QUALITIES:
        picture = jpeg(svg, quality)
        if len(picture) > MAX_SIZE: continue
        try:
            upload(picture)
        except urllib.error.HTTPError as e:
            if e.code != 413: raise  # 413: too big for the memory, and the clock may not use its flash
            continue
        if ask("/image.json")["inMemory"]:  # False when it went to flash, which the user can allow
            return True
    return False

def main():
    sent = None  # Screen, location and minute of the last picture
    pause_until = 0
    while True:
        try:
            settings = ask("/app.json")
            name, location = settings.get("mode", "image"), settings.get("location", "").strip()
            now = (name, location, int(time.time() // 60))
            if name in SCREENS and now != sent and time.monotonic() >= pause_until:
                sent = now  # Also after a failure: the next try is a minute later
                if not send(name, location):
                    pause_until = time.monotonic() + TOO_BIG_PAUSE
                    print(f"{name}: does not fit in the clock's memory, trying again in an hour", file=sys.stderr, flush=True)
        except urllib.error.HTTPError as e:
            print(f"the clock refused: {e.code} {e.read(200).decode(errors='replace')}", file=sys.stderr, flush=True)
        except (OSError, ValueError, LookupError, RuntimeError, subprocess.SubprocessError) as e:
            print(f"not sent: {e}", file=sys.stderr, flush=True)
        time.sleep(POLL)

if __name__ == "__main__":
    main()
