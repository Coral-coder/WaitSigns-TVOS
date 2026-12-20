"""Turns the combined history and forecasts into answers: lightest park, heat map, flow, baselines, plans.

Everything forward-looking here is an estimate from the model.
"""
import time
from collections import defaultdict
from datetime import datetime, date, timedelta
from statistics import median
from zoneinfo import ZoneInfo

from .calendar_features import day_features
from .util import now


def _tz(db, park_id):
    p = db.one("SELECT tz FROM parks WHERE id=?", (park_id,))
    return ZoneInfo((p or {}).get("tz") or "America/New_York")


def _day_bounds(tz, d: date):
    start = datetime(d.year, d.month, d.day, tzinfo=tz)
    return int(start.timestamp()), int((start + timedelta(days=1)).timestamp())


def baseline(db, park_id):
    """Median of the park's daily average standby over the last year of recorded and imported days."""
    since = now() - 365 * 86400
    rows = db.query(
        "SELECT date(r.ts, 'unixepoch') AS d, AVG(r.standby) AS a, COUNT(*) AS n FROM readings r "
        "JOIN entities e ON e.id=r.entity_id WHERE r.park_id=? AND r.ts>? AND r.standby IS NOT NULL "
        "AND r.status='OPERATING' AND e.type='ATTRACTION' GROUP BY d HAVING n >= 30", (park_id, since))
    if len(rows) < 5:
        rows = db.query(
            "SELECT date(r.ts, 'unixepoch') AS d, AVG(r.standby) AS a, COUNT(*) AS n FROM readings r "
            "JOIN entities e ON e.id=r.entity_id WHERE r.park_id=? AND r.standby IS NOT NULL "
            "AND r.status='OPERATING' AND e.type='ATTRACTION' GROUP BY d HAVING n >= 30", (park_id,))
    if not rows:
        return None
    return {"average": median(r["a"] for r in rows), "days": len(rows)}


def days_ahead(db, days=14):
    """Per date: each park's expected average wait against its own baseline, and the lightest park."""
    parks = db.query("SELECT id, name FROM parks")
    base = {p["id"]: baseline(db, p["id"]) for p in parks}
    out = []
    today = datetime.now(ZoneInfo("America/New_York")).date()
    for k in range(days):
        d = today + timedelta(days=k)
        entries = []
        for p in parks:
            lo, hi = _day_bounds(_tz(db, p["id"]), d)
            row = db.one("SELECT AVG(minutes) AS a, COUNT(*) AS n FROM forecasts WHERE park_id=? AND ts>=? AND ts<?",
                         (p["id"], lo, hi))
            if not row or not row["n"]:
                continue
            b = base[p["id"]]
            entries.append({"park_id": p["id"], "park": p["name"], "expected_average": round(row["a"], 1),
                            "index": round(row["a"] / b["average"], 2) if b and b["average"] else None})
        if not entries:
            continue
        ranked = sorted(entries, key=lambda e: (e["index"] if e["index"] is not None else 99, e["expected_average"]))
        f = day_features(d)
        out.append({"date": d.isoformat(), "holiday": f["holiday_name"], "parks": ranked,
                    "lightest": ranked[0]["park_id"]})
    return out


def _latest_live(db, park_id, max_age=1200):
    rows = db.query(
        "SELECT r.entity_id, r.standby, r.status FROM readings r WHERE r.park_id=? AND r.source='themeparks' "
        "AND r.ts = (SELECT MAX(ts) FROM readings WHERE park_id=? AND source='themeparks') AND r.ts > ?",
        (park_id, park_id, now() - max_age))
    return {r["entity_id"]: r for r in rows}


def heatmap(db, park_id, at=None):
    """Points with weights (minutes) for every placed ride: live now, or the forecast at a time."""
    ents = {e["id"]: e for e in db.query(
        "SELECT id, name, lat, lon, land FROM entities WHERE park_id=? AND type='ATTRACTION' AND lat IS NOT NULL", (park_id,))}
    values = {}
    source = "live"
    if at is None:
        for eid, r in _latest_live(db, park_id).items():
            if r["status"] == "OPERATING" and r["standby"] is not None:
                values[eid] = r["standby"]
    if not values:
        t = at or now()
        source = "forecast"
        slot = t - t % 900
        for r in db.query("SELECT entity_id, minutes FROM forecasts WHERE park_id=? AND ts=?", (park_id, slot)):
            values[r["entity_id"]] = r["minutes"]
    points = [{"id": eid, "name": ents[eid]["name"], "lat": ents[eid]["lat"], "lon": ents[eid]["lon"],
               "minutes": round(v, 1), "land": ents[eid]["land"]} for eid, v in values.items() if eid in ents]
    lands = defaultdict(list)
    for p in points:
        lands[p["land"] or "Other"].append(p)
    areas = [{"land": k, "minutes": round(sum(x["minutes"] for x in v) / len(v), 1),
              "lat": sum(x["lat"] for x in v) / len(v), "lon": sum(x["lon"] for x in v) / len(v), "rides": len(v)}
             for k, v in lands.items()]
    return {"park_id": park_id, "source": source, "points": points, "areas": sorted(areas, key=lambda a: -a["minutes"])}


def flow(db, park_id, d: date):
    """Expected average wait by land through the day, in 30-minute steps."""
    lo, hi = _day_bounds(_tz(db, park_id), d)
    rows = db.query(
        "SELECT (f.ts / 1800) * 1800 AS s, COALESCE(e.land, 'Other') AS land, AVG(f.minutes) AS a FROM forecasts f "
        "JOIN entities e ON e.id=f.entity_id WHERE f.park_id=? AND f.ts>=? AND f.ts<? GROUP BY s, land ORDER BY s",
        (park_id, lo, hi))
    series = defaultdict(list)
    for r in rows:
        series[r["land"]].append({"ts": r["s"], "minutes": round(r["a"], 1)})
    return {"park_id": park_id, "date": d.isoformat(), "lands": series}


def typical_week(db, park_id):
    """From the recorded and imported history: the park's average standby by weekday and hour."""
    tz = _tz(db, park_id)
    rows = db.query(
        "SELECT (r.ts / 3600) * 3600 AS h, AVG(r.standby) AS a FROM readings r JOIN entities e ON e.id=r.entity_id "
        "WHERE r.park_id=? AND r.standby IS NOT NULL AND r.status='OPERATING' AND e.type='ATTRACTION' GROUP BY h",
        (park_id,))
    cells = defaultdict(list)
    for r in rows:
        dt = datetime.fromtimestamp(r["h"], tz)
        cells[(dt.weekday(), dt.hour)].append(r["a"])
    return [{"weekday": k[0], "hour": k[1], "minutes": round(median(v), 1), "samples": len(v)}
            for k, v in sorted(cells.items())]


def ride_best_times(db, park_id, d: date, top=3):
    lo, hi = _day_bounds(_tz(db, park_id), d)
    rows = db.query(
        "SELECT f.entity_id, e.name, f.ts, f.minutes FROM forecasts f JOIN entities e ON e.id=f.entity_id "
        "WHERE f.park_id=? AND f.ts>=? AND f.ts<? ORDER BY f.entity_id, f.minutes", (park_id, lo, hi))
    out = defaultdict(list)
    names = {}
    for r in rows:
        names[r["entity_id"]] = r["name"]
        if len(out[r["entity_id"]]) < top:
            out[r["entity_id"]].append({"ts": r["ts"], "minutes": round(r["minutes"], 1)})
    peak = {r["entity_id"]: r["m"] for r in db.query(
        "SELECT entity_id, MAX(minutes) AS m FROM forecasts WHERE park_id=? AND ts>=? AND ts<? GROUP BY entity_id",
        (park_id, lo, hi))}
    return sorted([{"id": k, "name": names[k], "best": v, "peak": round(peak.get(k, 0), 1)} for k, v in out.items()],
                  key=lambda x: -x["peak"])


def plan(db, park_id, d: date, ride_ids=None, step_minutes=15):
    """A ride order for the day: always the ride whose expected wait is lowest against its own peak next.

    Time between rides is the expected wait plus a fixed allowance for riding and walking (step_minutes),
    which is an assumption, not a measured value.
    """
    lo, hi = _day_bounds(_tz(db, park_id), d)
    rows = db.query("SELECT entity_id, ts, minutes FROM forecasts WHERE park_id=? AND ts>=? AND ts<? ORDER BY ts",
                    (park_id, lo, hi))
    if not rows:
        return {"park_id": park_id, "date": d.isoformat(), "steps": [], "note": "No forecast for this day."}
    by = defaultdict(dict)
    for r in rows:
        by[r["entity_id"]][r["ts"]] = r["minutes"]
    names = {e["id"]: e["name"] for e in db.query("SELECT id, name FROM entities WHERE park_id=?", (park_id,))}
    todo = [e for e in (ride_ids or sorted(by, key=lambda e: -max(by[e].values()))[:10]) if e in by]
    peak = {e: max(by[e].values()) or 1 for e in todo}
    t = max(min(r["ts"] for r in rows), now() - now() % 900 if d == date.today() else 0)
    end = max(r["ts"] for r in rows)
    steps = []
    while todo and t <= end:
        slot = t - t % 900
        cand = [(by[e].get(slot), e) for e in todo if by[e].get(slot) is not None]
        if not cand:
            t += 900
            continue
        wait, e = min(cand, key=lambda c: c[0] / peak[c[1]])
        steps.append({"id": e, "name": names.get(e, e), "at": slot, "expected_wait": round(wait, 1)})
        todo.remove(e)
        t = slot + int((wait + step_minutes) * 60)
    return {"park_id": park_id, "date": d.isoformat(), "steps": steps, "step_allowance_minutes": step_minutes}


def model_info(db):
    """The newest trained model: when, how far it missed on days it never saw, and the same-day carry-over."""
    run = db.one("SELECT ts, device, rows, holdout_mae, holdout_rows, note FROM model_runs ORDER BY ts DESC LIMIT 1")
    if not run:
        return None
    info = {"ts": run["ts"], "device": run["device"], "rows": run["rows"],
            "miss": round(run["holdout_mae"], 2) if run["holdout_mae"] is not None else None,
            "miss_rows": run["holdout_rows"], "note": run["note"]}
    import json
    for key in ("same_day", "miss_by_days", "same_day_miss"):
        row = db.one("SELECT value FROM model_info WHERE key=?", (key,))
        if row:
            try:
                info[key] = json.loads(row["value"])
            except ValueError:
                pass
    return info


def predictions(db, park_id, days=7):
    """What the app shows as ParkWait's prediction: today's curve for every ride the model knows at this park,
    and the park's average curve (over those rides) for each day ahead."""
    tz = _tz(db, park_id)
    today = datetime.now(tz).date()
    names = {e["id"]: e["name"] for e in db.query("SELECT id, name FROM entities WHERE park_id=?", (park_id,))}
    out = []
    for k in range(days):
        d = today + timedelta(days=k)
        lo, hi = _day_bounds(tz, d)
        rows = db.query("SELECT entity_id, ts, minutes FROM forecasts WHERE park_id=? AND ts>=? AND ts<? ORDER BY ts",
                        (park_id, lo, hi))
        if not rows:
            continue
        slots = defaultdict(list)
        rides = defaultdict(list)
        for r in rows:
            slots[r["ts"]].append(r["minutes"])
            if k == 0:
                rides[r["entity_id"]].append({"ts": r["ts"], "minutes": round(r["minutes"], 1)})
        entry = {"date": d.isoformat(),
                 "park": [{"ts": t, "minutes": round(sum(v) / len(v), 1)} for t, v in sorted(slots.items())],
                 "ride_count": len({r["entity_id"] for r in rows})}
        if k == 0:
            entry["rides"] = [{"id": e, "name": names.get(e, e), "points": p} for e, p in rides.items()]
        out.append(entry)
    return {"park_id": park_id, "model": model_info(db), "days": out}


# ---- MagicBand counts (crowd density from the phones' Bluetooth) --------------------------------

BAND_SLOT = 900  # 15 minutes


def band_record(db, park_id, device, bands, window_s, ts=None, now=None):
    """Stores one phone's count of distinct MagicBands heard over its last window_s seconds."""
    now = int(now if now is not None else time.time())
    ts = int(ts) if ts is not None else now
    if abs(ts - now) > 3600:  # a phone clock far off: the server's time
        ts = now
    ts -= ts % 60
    bands = max(0, min(int(bands), 5000))
    window_s = max(10, min(int(window_s), 600))
    db.execute("INSERT OR REPLACE INTO band_counts(park_id, ts, device, bands, window_s) VALUES(?,?,?,?,?)",
               (park_id, ts, (device or "?")[:80], bands, window_s))
    db.execute("DELETE FROM band_counts WHERE ts < ?", (now - 400 * 86400,))
    return {"park_id": park_id, "ts": ts, "bands": bands}


# ---- Busy-park correction (real time at each ride against the MagicBands heard) ----------------------

BUSY_NEED = 8  # rides with a band count before the correction is used


def ride_time_record(db, park_id, device, ride_id, ts, stayed, posted, projected, bands, now=None):
    """Stores one ride a phone saw its owner ride: minutes there (line and ride), the wait posted and
    projected when they got there, and the MagicBands the phone heard then."""
    now = int(now if now is not None else time.time())
    ts = int(ts) if ts is not None else now
    if abs(ts - now) > 7 * 86400:
        ts = now
    stayed = max(0.0, min(float(stayed), 360.0))
    num = lambda v, hi: None if v is None else max(0, min(int(v), hi))
    db.execute("INSERT OR REPLACE INTO ride_times(device, ride_id, park_id, ts, stayed, posted, projected, bands) "
               "VALUES(?,?,?,?,?,?,?,?)", ((device or "?")[:80], str(ride_id)[:120], park_id, ts, stayed,
                                         num(posted, 600), num(projected, 600), num(bands, 5000)))
    return {"park_id": park_id, "ride": ride_id, "ts": ts}


def busy_correction(db, now=None):
    """How much longer lines really run when more MagicBands are around, learned from the rides the phones
    saw: real minutes there over the wait shown then (projected, else posted), fitted as a straight line
    against the band count. Minutes added per band over the typical count. Rides of every park count.
    Not used (ready false) until BUSY_NEED rides with a band count, a spread of counts and a rising line."""
    now = int(now if now is not None else time.time())
    rows = db.query("SELECT stayed, posted, projected, bands FROM ride_times WHERE bands IS NOT NULL "
                    "AND ts >= ?", (now - 365 * 86400,))
    pts = []
    for r in rows:
        shown = r["projected"] if r["projected"] is not None else r["posted"]
        if shown is None:
            continue
        pts.append((float(r["bands"]), float(r["stayed"]) - float(shown)))
    out = {"rides": len(pts), "need": BUSY_NEED, "ready": False, "per_band": 0.0, "typical_bands": None}
    if not pts:
        return out
    xs = sorted(p[0] for p in pts)
    typical = xs[len(xs) // 2]
    out["typical_bands"] = typical
    if len(pts) < BUSY_NEED:
        return out
    # A ride or two far off (a stop, a long meal nearby) shouldn't swing the line: clip the extra minutes.
    ex = sorted(p[1] for p in pts)
    lo, hi = ex[len(ex) // 10], ex[-1 - len(ex) // 10]
    pts = [(x, min(max(y, lo), hi)) for x, y in pts]
    mx = sum(p[0] for p in pts) / len(pts)
    my = sum(p[1] for p in pts) / len(pts)
    sxx = sum((p[0] - mx) ** 2 for p in pts)
    if sxx <= 0:
        return out
    slope = sum((p[0] - mx) * (p[1] - my) for p in pts) / sxx
    out["per_band"] = round(max(0.0, slope), 4)
    out["ready"] = slope > 0
    return out


def band_density(db, park_id, now=None):
    """Today's MagicBand counts in 15-minute slots (the average of every phone's counts in the slot),
    the newest slot, and the usual for this time of day on earlier days."""
    now = int(now if now is not None else time.time())
    tz = _tz(db, park_id)
    today = datetime.fromtimestamp(now, tz).date()
    lo, hi = _day_bounds(tz, today)
    rows = db.query("SELECT ts, bands FROM band_counts WHERE park_id=? AND ts>=? AND ts<?", (park_id, lo, hi))
    slots = defaultdict(list)
    for r in rows:
        slots[r["ts"] - (r["ts"] - lo) % BAND_SLOT].append(r["bands"])
    points = [{"ts": t, "bands": round(sum(v) / len(v), 1), "counts": len(v)} for t, v in sorted(slots.items())]
    latest = None
    recent = [r["bands"] for r in rows if r["ts"] >= now - BAND_SLOT]
    if recent:
        latest = {"bands": round(sum(recent) / len(recent), 1), "counts": len(recent)}
    # Usual: the same 15 minutes of the day on earlier days, when there were counts then.
    here = datetime.fromtimestamp(now, tz)
    minute = here.hour * 60 + here.minute
    minute -= minute % 15
    past = db.query("SELECT ts, bands FROM band_counts WHERE park_id=? AND ts<? AND ts>=?",
                    (park_id, lo, lo - 60 * 86400))
    same = []
    for r in past:
        t = datetime.fromtimestamp(r["ts"], tz)
        m = t.hour * 60 + t.minute
        if m - m % 15 == minute:
            same.append(r["bands"])
    usual = {"bands": round(sum(same) / len(same), 1), "counts": len(same)} if same else None
    total = db.one("SELECT COUNT(*) AS n, MIN(ts) AS first FROM band_counts WHERE park_id=?", (park_id,))
    return {"park_id": park_id, "now": latest, "usual": usual, "today": points,
            "stored": total["n"] if total else 0, "since": total["first"] if total else None}


# ---- Park beacons (where each Disney Bluetooth beacon sits, from phones with a good GPS fix) -------

BEACON_KEEP_DAYS = 60
BEACON_MAX_ACC = 25.0      # metres: readings with a worse GPS fix are not kept
BEACON_MAX_BATCH = 500


def beacon_record(db, park_id, device, reads, now=None):
    """Stores a phone's beacon sightings, each tied to the phone's GPS fix when it heard them.
    A read is {"b": beacon id, "p": payload hex, "r": rssi, "lat", "lon", "acc", "ts"}."""
    now = int(now if now is not None else time.time())
    rows = []
    for x in (reads or [])[:BEACON_MAX_BATCH]:
        try:
            b = str(x["b"])[:64]
            lat, lon, acc = float(x["lat"]), float(x["lon"]), float(x["acc"])
            rssi = int(x["r"])
        except (KeyError, TypeError, ValueError):
            continue
        if not b or not (-90 <= lat <= 90 and -180 <= lon <= 180) or not (0 < acc <= BEACON_MAX_ACC):
            continue
        if not (-127 <= rssi <= 20):
            continue
        ts = int(x.get("ts") or now)
        if abs(ts - now) > 3600:
            ts = now
        payload = "".join(c for c in str(x.get("p") or "").upper() if c in "0123456789ABCDEF")[:62]
        rows.append((park_id, ts, (device or "?")[:80], b, payload, rssi, lat, lon, acc))
    if rows:
        db.executemany("INSERT INTO beacon_reads(park_id, ts, device, beacon, payload, rssi, lat, lon, acc) "
                       "VALUES(?,?,?,?,?,?,?,?,?)", rows)
    db.execute("DELETE FROM beacon_reads WHERE ts < ?", (now - BEACON_KEEP_DAYS * 86400,))
    return {"park_id": park_id, "stored": len(rows), "skipped": len(reads or []) - len(rows)}


def _place(reads):
    """Where one beacon sits: the GPS fixes of its strongest sightings (the phone was closest then),
    weighted by signal and by how sure each fix was. Spread is how far those fixes sit from that spot."""
    from .util import haversine
    reads = sorted(reads, key=lambda r: r["rssi"], reverse=True)
    top = reads[:max(3, len(reads) // 5)]
    ws = [(10 ** ((r["rssi"] + 100) / 20.0)) / max(r["acc"], 3.0) ** 2 for r in top]
    total = sum(ws)
    lat = sum(w * r["lat"] for w, r in zip(ws, top)) / total
    lon = sum(w * r["lon"] for w, r in zip(ws, top)) / total
    spread = (sum(w * haversine(lat, lon, r["lat"], r["lon"]) ** 2 for w, r in zip(ws, top)) / total) ** 0.5
    return lat, lon, spread, top[0]["rssi"]


def beacon_places(db, park_id, min_reads=3):
    """Every beacon heard in a park with where it most likely sits. Beacons are listed by the id the phone
    gave them and, separately, by what they broadcast ("payload:<hex>"), since which of the two stays the
    same for one beacon isn't known yet; a wide spread means that id doesn't pin one place."""
    rows = db.query("SELECT beacon, payload, rssi, lat, lon, acc, ts FROM beacon_reads WHERE park_id=?", (park_id,))
    groups = defaultdict(list)
    for r in rows:
        groups[r["beacon"]].append(r)
        if r["payload"]:
            groups["payload:" + r["payload"]].append(r)
    out = []
    for key, reads in groups.items():
        if len(reads) < min_reads:
            continue
        lat, lon, spread, best = _place(reads)
        out.append({"id": key, "lat": round(lat, 7), "lon": round(lon, 7), "spread_m": round(spread, 1),
                    "reads": len(reads), "best_rssi": best, "last": max(r["ts"] for r in reads)})
    out.sort(key=lambda b: (b["spread_m"], -b["reads"]))
    total = db.one("SELECT COUNT(*) AS n FROM beacon_reads WHERE park_id=?", (park_id,))
    return {"park_id": park_id, "beacons": out, "stored": total["n"] if total else 0}
