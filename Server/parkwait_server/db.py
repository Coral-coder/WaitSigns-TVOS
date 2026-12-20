import sqlite3
import threading
from pathlib import Path

SCHEMA = """
PRAGMA journal_mode=WAL;
CREATE TABLE IF NOT EXISTS parks(
  id TEXT PRIMARY KEY, name TEXT, destination TEXT, tz TEXT, lat REAL, lon REAL, qt_id INTEGER);
CREATE TABLE IF NOT EXISTS entities(
  id TEXT PRIMARY KEY, park_id TEXT, name TEXT, type TEXT, lat REAL, lon REAL, land TEXT);
CREATE TABLE IF NOT EXISTS readings(
  ts INTEGER, entity_id TEXT, park_id TEXT, source TEXT, status TEXT,
  standby INTEGER, actual INTEGER, single INTEGER, return_state TEXT, paid_price TEXT,
  PRIMARY KEY(entity_id, ts, source));
CREATE INDEX IF NOT EXISTS readings_park_ts ON readings(park_id, ts);
CREATE TABLE IF NOT EXISTS hours(
  park_id TEXT, date TEXT, open_ts INTEGER, close_ts INTEGER, type TEXT,
  PRIMARY KEY(park_id, date, type));
CREATE TABLE IF NOT EXISTS weather(
  park_id TEXT, ts INTEGER, temp REAL, precip REAL, precip_prob REAL, code INTEGER, kind TEXT,
  PRIMARY KEY(park_id, ts));
CREATE TABLE IF NOT EXISTS day_meta(
  date TEXT PRIMARY KEY, holiday INTEGER, holiday_name TEXT, holiday_metric REAL,
  school_in_session REAL, season TEXT, source TEXT);
CREATE TABLE IF NOT EXISTS forecasts(
  entity_id TEXT, park_id TEXT, ts INTEGER, minutes REAL, PRIMARY KEY(entity_id, ts));
CREATE INDEX IF NOT EXISTS forecasts_park_ts ON forecasts(park_id, ts);
CREATE TABLE IF NOT EXISTS model_runs(
  ts INTEGER, device TEXT, rows INTEGER, epochs INTEGER, holdout_mae REAL, holdout_rows INTEGER, note TEXT);
CREATE TABLE IF NOT EXISTS imports(
  name TEXT PRIMARY KEY, ts INTEGER, rows INTEGER, status TEXT);
CREATE TABLE IF NOT EXISTS log(ts INTEGER, kind TEXT, message TEXT);
CREATE TABLE IF NOT EXISTS model_info(key TEXT PRIMARY KEY, value TEXT);
CREATE TABLE IF NOT EXISTS band_counts(
  park_id TEXT, ts INTEGER, device TEXT, bands INTEGER, window_s INTEGER,
  PRIMARY KEY(park_id, ts, device));
CREATE INDEX IF NOT EXISTS band_counts_ts ON band_counts(park_id, ts);
CREATE TABLE IF NOT EXISTS beacon_reads(
  park_id TEXT, ts INTEGER, device TEXT, beacon TEXT, payload TEXT, rssi INTEGER,
  lat REAL, lon REAL, acc REAL);
CREATE INDEX IF NOT EXISTS beacon_reads_park ON beacon_reads(park_id, beacon);
CREATE TABLE IF NOT EXISTS shows(
  entity_id TEXT, park_id TEXT, start_ts INTEGER, end_ts INTEGER, kind TEXT, name TEXT, source TEXT,
  PRIMARY KEY(entity_id, start_ts, source));
CREATE INDEX IF NOT EXISTS shows_park ON shows(park_id, start_ts);
CREATE TABLE IF NOT EXISTS ride_times(
  device TEXT, ride_id TEXT, park_id TEXT, ts INTEGER, stayed REAL, posted INTEGER, projected INTEGER,
  bands INTEGER, PRIMARY KEY(device, ride_id, ts));
CREATE TABLE IF NOT EXISTS ride_closures(
  entity_id TEXT, park_id TEXT, start_ts INTEGER, end_ts INTEGER, source TEXT,
  PRIMARY KEY(entity_id, start_ts, source));
CREATE INDEX IF NOT EXISTS ride_closures_park ON ride_closures(park_id, start_ts);
"""


class DB:
    def __init__(self, path: Path):
        self.path = path
        self.lock = threading.RLock()
        self.conn = sqlite3.connect(str(path), check_same_thread=False, timeout=30)
        self.conn.row_factory = sqlite3.Row
        self.conn.executescript(SCHEMA)
        self.conn.commit()

    def execute(self, sql, args=()):
        with self.lock:
            cur = self.conn.execute(sql, args)
            self.conn.commit()
            return cur

    def executemany(self, sql, rows):
        with self.lock:
            self.conn.executemany(sql, rows)
            self.conn.commit()

    def query(self, sql, args=()):
        with self.lock:
            return [dict(r) for r in self.conn.execute(sql, args).fetchall()]

    def one(self, sql, args=()):
        rows = self.query(sql, args)
        return rows[0] if rows else None

    def note(self, kind: str, message: str):
        import time
        self.execute("INSERT INTO log(ts, kind, message) VALUES(?,?,?)", (int(time.time()), kind, message[:2000]))
        self.execute("DELETE FROM log WHERE ts < ?", (int(time.time()) - 30 * 86400,))
