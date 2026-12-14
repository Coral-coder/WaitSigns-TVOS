import re
import time
from datetime import datetime, timezone
from zoneinfo import ZoneInfo

import requests

SESSION = requests.Session()
SESSION.headers["User-Agent"] = "ParkWait-home-server/1.1"


def get_json(url, params=None, timeout=30):
    r = SESSION.get(url, params=params, timeout=timeout)
    r.raise_for_status()
    return r.json()


def parse_iso(s):
    if not s:
        return None
    try:
        s = s.replace("Z", "+00:00")
        d = datetime.fromisoformat(s)
        if d.tzinfo is None:
            d = d.replace(tzinfo=timezone.utc)
        return int(d.timestamp())
    except ValueError:
        return None


def now() -> int:
    return int(time.time())


def local(ts: int, tz: str) -> datetime:
    return datetime.fromtimestamp(ts, ZoneInfo(tz or "America/New_York"))


def slot_of(dt: datetime) -> int:
    return dt.hour * 4 + dt.minute // 15


_STOP = {"the", "a", "an", "of", "and", "s", "disney", "disneys", "ride", "attraction", "starring", "presented", "by"}


def name_tokens(name: str) -> set:
    t = re.sub(r"[^a-z0-9 ]", " ", (name or "").lower().replace("'", ""))
    return {w for w in t.split() if w and w not in _STOP}


def name_match(a: str, b: str) -> float:
    ta, tb = name_tokens(a), name_tokens(b)
    if not ta or not tb:
        return 0.0
    return len(ta & tb) / len(ta | tb)


def haversine(lat1, lon1, lat2, lon2) -> float:
    from math import radians, sin, cos, atan2, sqrt
    r = 6371000.0
    p1, p2 = radians(lat1), radians(lat2)
    dp, dl = radians(lat2 - lat1), radians(lon2 - lon1)
    a = sin(dp / 2) ** 2 + cos(p1) * cos(p2) * sin(dl / 2) ** 2
    return 2 * r * atan2(sqrt(a), sqrt(1 - a))
