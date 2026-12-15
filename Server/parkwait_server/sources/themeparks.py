"""ThemeParks.wiki: park list, places, live waits and hours (free, no key)."""
from ..util import get_json, parse_iso, now

BASE = "https://api.themeparks.wiki/v1"
KINDS = ("ATTRACTION", "SHOW", "RESTAURANT")


def sync_parks(db, destinations):
    data = get_json(f"{BASE}/destinations")
    wanted = []
    for d in data.get("destinations", []):
        if any(w.lower() in (d.get("name") or "").lower() for w in destinations):
            for p in d.get("parks", []):
                wanted.append((p["id"], p.get("name") or "", d.get("name") or ""))
    for pid, name, dest in wanted:
        kids = get_json(f"{BASE}/entity/{pid}/children").get("children", [])
        rows, lats, lons = [], [], []
        for c in kids:
            loc = c.get("location") or {}
            lat, lon = loc.get("latitude"), loc.get("longitude")
            kind = c.get("entityType")
            if kind not in KINDS:
                continue
            rows.append((c["id"], pid, (c.get("name") or "").strip(), kind, lat, lon))
            if kind == "ATTRACTION" and lat is not None and lon is not None:
                lats.append(lat)
                lons.append(lon)
        db.executemany(
            "INSERT INTO entities(id, park_id, name, type, lat, lon) VALUES(?,?,?,?,?,?) "
            "ON CONFLICT(id) DO UPDATE SET park_id=excluded.park_id, name=excluded.name, type=excluded.type, "
            "lat=COALESCE(excluded.lat, entities.lat), lon=COALESCE(excluded.lon, entities.lon)", rows)
        lat = sum(lats) / len(lats) if lats else None
        lon = sum(lons) / len(lons) if lons else None
        db.execute(
            "INSERT INTO parks(id, name, destination, lat, lon) VALUES(?,?,?,?,?) "
            "ON CONFLICT(id) DO UPDATE SET name=excluded.name, destination=excluded.destination, "
            "lat=COALESCE(excluded.lat, parks.lat), lon=COALESCE(excluded.lon, parks.lon)",
            (pid, name, dest, lat, lon))
    return len(wanted)


def poll_live(db):
    ts = now()
    total = 0
    for park in db.query("SELECT id FROM parks"):
        pid = park["id"]
        data = get_json(f"{BASE}/entity/{pid}/live")
        rows = []
        shows = []
        for item in data.get("liveData", []):
            kind = item.get("entityType")
            if kind not in KINDS:
                continue
            q = item.get("queue") or {}
            standby = (q.get("STANDBY") or {}).get("waitTime")
            single = (q.get("SINGLE_RIDER") or {}).get("waitTime")
            ret = (q.get("RETURN_TIME") or {}).get("state")
            paid = q.get("PAID_RETURN_TIME") or {}
            price = (paid.get("price") or {}).get("formatted") if paid.get("state") == "AVAILABLE" else None
            if kind == "RESTAURANT":
                sizes = [d for d in (item.get("diningAvailability") or []) if d.get("waitTime") is not None]
                if sizes:
                    standby = min(sizes, key=lambda d: d.get("partySize") or 99).get("waitTime")
            if kind == "SHOW":
                shows.extend(_showtimes(item, pid))
            rows.append((ts, item["id"], pid, "themeparks", item.get("status"),
                         int(round(standby)) if standby is not None else None, None,
                         int(round(single)) if single is not None else None, ret, price))
            db.execute("INSERT INTO entities(id, park_id, name, type) VALUES(?,?,?,?) ON CONFLICT(id) DO NOTHING",
                       (item["id"], pid, (item.get("name") or "").strip(), kind))
        db.executemany("INSERT OR IGNORE INTO readings VALUES(?,?,?,?,?,?,?,?,?,?)", rows)
        if shows:
            db.executemany("INSERT OR REPLACE INTO shows VALUES(?,?,?,?,?,?,?)", shows)
        total += len(rows)
    return total


def show_kind(name):
    """parade, fireworks, night show or show, from the show's name."""
    n = (name or "").lower()
    if any(w in n for w in ("parade", "festival of fantasy", "cavalcade", "starlight")):
        return "parade"
    if any(w in n for w in ("firework", "happily ever after", "luminous", "epcot forever")):
        return "fireworks"
    if "fantasmic" in n or "harmonious" in n or "nighttime" in n:
        return "night show"
    return "show"


def _showtimes(item, pid):
    """Today's show times from a SHOW item's live data (start, and end when given)."""
    out = []
    name = (item.get("name") or "").strip()
    for s in item.get("showtimes") or []:
        st = parse_iso(s.get("startTime"))
        if not st:
            continue
        en = parse_iso(s.get("endTime")) or None
        out.append((item["id"], pid, st, en, show_kind(name), name, "themeparks"))
    return out


def sync_hours(db):
    for park in db.query("SELECT id FROM parks"):
        data = get_json(f"{BASE}/entity/{park['id']}/schedule")
        tz = data.get("timezone")
        if tz:
            db.execute("UPDATE parks SET tz=? WHERE id=?", (tz, park["id"]))
        rows = []
        for e in data.get("schedule") or []:
            o, c = parse_iso(e.get("openingTime")), parse_iso(e.get("closingTime"))
            if e.get("date") and o and c:
                rows.append((park["id"], e["date"], o, c, e.get("type") or ""))
        db.executemany("INSERT OR REPLACE INTO hours VALUES(?,?,?,?,?)", rows)
