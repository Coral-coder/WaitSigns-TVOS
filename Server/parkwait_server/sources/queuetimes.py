"""Queue-Times.com live API (free; requires showing "Powered by Queue-Times.com").

Used for its land grouping (where each ride sits) and as a second live reading.
"""
from ..util import get_json, now, haversine, name_match

BASE = "https://queue-times.com"


def link_parks(db):
    """Matches each Queue-Times park to the nearest ThemeParks.wiki park (within 3 km)."""
    groups = get_json(f"{BASE}/parks.json")
    parks = [p for p in db.query("SELECT id, lat, lon FROM parks") if p["lat"] is not None]
    linked = 0
    for g in groups:
        for qp in g.get("parks", []):
            try:
                lat, lon = float(qp["latitude"]), float(qp["longitude"])
            except (TypeError, ValueError, KeyError):
                continue
            # Queue-Times lists at least one North American park with its longitude's minus sign missing.
            if qp.get("continent") == "North America" and lon > 0:
                lon = -lon
            best, dist = None, 3000.0
            for p in parks:
                d = haversine(lat, lon, p["lat"], p["lon"])
                if d < dist:
                    best, dist = p, d
            if best:
                db.execute("UPDATE parks SET qt_id=? WHERE id=?", (qp["id"], best["id"]))
                linked += 1
    return linked


def poll(db):
    ts = now()
    total = 0
    for park in db.query("SELECT id, qt_id FROM parks WHERE qt_id IS NOT NULL"):
        data = get_json(f"{BASE}/parks/{park['qt_id']}/queue_times.json")
        ents = db.query("SELECT id, name FROM entities WHERE park_id=? AND type='ATTRACTION'", (park["id"],))
        rows = []
        lands = [(l.get("name"), l.get("rides") or []) for l in data.get("lands") or []]
        lands.append((None, data.get("rides") or []))
        for land, rides in lands:
            for r in rides:
                match, score = None, 0.6
                for e in ents:
                    s = name_match(r.get("name"), e["name"])
                    if s > score:
                        match, score = e, s
                eid = match["id"] if match else f"qt:{park['qt_id']}:{r.get('id')}"
                if match is None:
                    db.execute("INSERT INTO entities(id, park_id, name, type) VALUES(?,?,?,?) ON CONFLICT(id) DO NOTHING",
                               (eid, park["id"], r.get("name"), "ATTRACTION"))
                if land:
                    db.execute("UPDATE entities SET land=? WHERE id=?", (land, eid))
                status = "OPERATING" if r.get("is_open") else "CLOSED"
                wait = r.get("wait_time") if r.get("is_open") else None
                rows.append((ts, eid, park["id"], "queuetimes", status, wait, None, None, None, None))
        db.executemany("INSERT OR IGNORE INTO readings VALUES(?,?,?,?,?,?,?,?,?,?)", rows)
        total += len(rows)
    return total
