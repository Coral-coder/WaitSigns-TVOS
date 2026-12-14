"""TouringPlans' released Walt Disney World ride wait files (personal, non-commercial use).

Each file is downloaded once; a file that can't be read is logged by name and skipped.
"""
import csv
import io
from datetime import datetime
from zoneinfo import ZoneInfo

from ..util import SESSION, name_match, now

# File -> (ride name as TouringPlans lists it, park name to look for)
RIDES = {
    "alien_saucers.csv": ("Alien Swirling Saucers", "Hollywood Studios"),
    "dinosaur.csv": ("DINOSAUR", "Animal Kingdom"),
    "expedition_everest.csv": ("Expedition Everest", "Animal Kingdom"),
    "flight_of_passage.csv": ("Avatar Flight of Passage", "Animal Kingdom"),
    "kilimanjaro_safaris.csv": ("Kilimanjaro Safaris", "Animal Kingdom"),
    "navi_river.csv": ("Na'vi River Journey", "Animal Kingdom"),
    "pirates_of_caribbean.csv": ("Pirates of the Caribbean", "Magic Kingdom"),
    "rock_n_rollercoaster.csv": ("Rock 'n' Roller Coaster", "Hollywood Studios"),
    "7_dwarfs_train.csv": ("Seven Dwarfs Mine Train", "Magic Kingdom"),
    "slinky_dog.csv": ("Slinky Dog Dash", "Hollywood Studios"),
    "soarin.csv": ("Soarin'", "EPCOT"),
    "spaceship_earth.csv": ("Spaceship Earth", "EPCOT"),
    "splash_mountain.csv": ("Splash Mountain", "Magic Kingdom"),
    "toy_story_mania.csv": ("Toy Story Mania!", "Hollywood Studios"),
}

DATE_COLS = ("date", "park_date")
TIME_COLS = ("datetime", "wait_datetime")
POSTED_COLS = ("SPOSTMIN", "spostmin", "wait_minutes_posted")
ACTUAL_COLS = ("SACTMIN", "sactmin", "wait_minutes_actual")
ORLANDO = ZoneInfo("America/New_York")


def _pick(header, names):
    for n in names:
        if n in header:
            return n
    return None


def _num(v):
    try:
        x = float(v)
    except (TypeError, ValueError):
        return None
    return int(round(x)) if x >= 0 else None


def _park(db, park_name):
    for p in db.query("SELECT id, name FROM parks"):
        if park_name.lower() in (p["name"] or "").lower():
            return p["id"]
    return None


def _entity(db, park_id, ride, fname):
    best, score = None, 0.5
    for e in db.query("SELECT id, name FROM entities WHERE park_id=? AND type='ATTRACTION'", (park_id,)):
        s = name_match(ride, e["name"])
        if s > score:
            best, score = e["id"], s
    if best:
        return best
    eid = "tp:" + fname.removesuffix(".csv")
    db.execute("INSERT INTO entities(id, park_id, name, type) VALUES(?,?,?,?) ON CONFLICT(id) DO NOTHING",
               (eid, park_id, ride, "ATTRACTION"))
    return eid


def _download(url):
    r = SESSION.get(url, timeout=600)
    r.raise_for_status()
    return r.content.decode("utf-8", errors="replace")


def import_rides(db, base, files, force=False):
    results = {}
    for fname in files:
        if fname not in RIDES:
            continue
        done = db.one("SELECT status FROM imports WHERE name=?", (fname,))
        if done and done["status"] == "ok" and not force:
            continue
        ride, park_name = RIDES[fname]
        park_id = _park(db, park_name)
        if not park_id:
            results[fname] = "no matching park yet"
            continue
        try:
            text = _download(base + fname)
            reader = csv.DictReader(io.StringIO(text))
            header = reader.fieldnames or []
            tcol, pcol, acol = _pick(header, TIME_COLS), _pick(header, POSTED_COLS), _pick(header, ACTUAL_COLS)
            if not tcol or not (pcol or acol):
                raise ValueError(f"unrecognised columns: {', '.join(header[:8])}")
            eid = _entity(db, park_id, ride, fname)
            rows = []
            for row in reader:
                try:
                    dt = datetime.strptime(row[tcol][:19], "%Y-%m-%d %H:%M:%S").replace(tzinfo=ORLANDO)
                except (ValueError, KeyError, TypeError):
                    continue
                posted = _num(row.get(pcol)) if pcol else None
                actual = _num(row.get(acol)) if acol else None
                if posted is None and actual is None:
                    continue
                rows.append((int(dt.timestamp()), eid, park_id, "touringplans", "OPERATING", posted, actual, None, None, None))
                if len(rows) >= 50000:
                    db.executemany("INSERT OR IGNORE INTO readings VALUES(?,?,?,?,?,?,?,?,?,?)", rows)
                    rows.clear()
            db.executemany("INSERT OR IGNORE INTO readings VALUES(?,?,?,?,?,?,?,?,?,?)", rows)
            n = db.one("SELECT COUNT(*) AS n FROM readings WHERE entity_id=? AND source='touringplans'", (eid,))["n"]
            db.execute("INSERT OR REPLACE INTO imports VALUES(?,?,?,?)", (fname, now(), n, "ok"))
            results[fname] = f"{n} readings"
        except Exception as e:  # noqa: BLE001 - logged and reported
            db.execute("INSERT OR REPLACE INTO imports VALUES(?,?,?,?)", (fname, now(), 0, f"failed: {e}"))
            db.note("import", f"{fname}: {e}")
            results[fname] = f"failed: {e}"
    return results


def import_metadata(db, base, force=False):
    fname = "metadata.csv"
    done = db.one("SELECT status FROM imports WHERE name=?", (fname,))
    if done and done["status"] == "ok" and not force:
        return "already imported"
    try:
        text = _download(base + fname)
        reader = csv.DictReader(io.StringIO(text))
        rows = []
        for row in reader:
            raw = row.get("date") or row.get("DATE") or ""
            d = None
            for fmt in ("%m/%d/%Y", "%Y-%m-%d"):
                try:
                    d = datetime.strptime(raw.strip(), fmt).date().isoformat()
                    break
                except ValueError:
                    pass
            if not d:
                continue
            hol = row.get("holiday") or row.get("HOLIDAY")
            metric = row.get("holidaym") or row.get("HOLIDAYM")
            insession = row.get("insession") or row.get("INSESSION")
            rows.append((d,
                         1 if str(hol).strip().lower() in ("1", "true", "yes") else 0,
                         (row.get("holidayn") or row.get("HOLIDAYN") or "").strip() or None,
                         _float(metric),
                         _float(str(insession).rstrip("%")) if insession else None,
                         (row.get("season") or row.get("SEASON") or "").strip() or None,
                         "touringplans"))
        db.executemany("INSERT OR REPLACE INTO day_meta VALUES(?,?,?,?,?,?,?)", rows)
        db.execute("INSERT OR REPLACE INTO imports VALUES(?,?,?,?)", (fname, now(), len(rows), "ok"))
        return f"{len(rows)} days"
    except Exception as e:  # noqa: BLE001
        db.execute("INSERT OR REPLACE INTO imports VALUES(?,?,?,?)", (fname, now(), 0, f"failed: {e}"))
        db.note("import", f"{fname}: {e}")
        return f"failed: {e}"


def _float(v):
    try:
        return float(v)
    except (TypeError, ValueError):
        return None
