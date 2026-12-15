"""Recent-history features for the wait model: how busy each ride, each ride at that hour, and its park
have been in the days before the forecast night, the same weekday in recent weeks, and the same weeks
a year earlier. A forecast made on night o for day d (k = d - o days ahead) only sees days up to o.

Everything is per local park day (day = date ordinal) and local hour, kept per ride from its first day,
so years with no readings cost nothing.
"""
import numpy as np

FEATURES = ["k", "o_ride1", "o_ride3", "o_ride7", "o_ride28", "o_rh1", "o_rh7", "o_rh28", "o_park1", "o_park7",
            "o_park28", "dow", "ly_ride", "ly_rh", "rh_ratio"]
VERSION = "lags-2"  # stored with the model; a server with another version retrains at start


def local_day_hour(tz_of, park, ts):
    """Local date ordinal and hour for each reading, by park time zone (one lookup per distinct hour)."""
    from datetime import datetime
    day = np.empty(len(ts), np.int64)
    hour = np.empty(len(ts), np.int64)
    hts = ts - ts % 3600
    for p in np.unique(park):
        m = park == p
        tz = tz_of(p)
        u, inv = np.unique(hts[m], return_inverse=True)
        dd = np.empty(len(u), np.int64)
        hh = np.empty(len(u), np.int64)
        for i, t in enumerate(u.tolist()):
            dt = datetime.fromtimestamp(t, tz)
            dd[i], hh[i] = dt.toordinal(), dt.hour
        day[m], hour[m] = dd[inv], hh[inv]
    return day, hour


class _Daily:
    """Daily means over one span of days, with running sums for windowed means."""

    def __init__(self, first, days, values):
        self.first = int(first)
        n = int(days.max() - first + 1)
        idx = days - first
        s = np.bincount(idx, weights=values, minlength=n)
        c = np.bincount(idx, minlength=n)
        with np.errstate(invalid="ignore", divide="ignore"):
            self.mean = np.where(c > 0, s / np.maximum(c, 1), np.nan)
        have = ~np.isnan(self.mean)
        self.cv = np.concatenate([[0.0], np.cumsum(np.where(have, self.mean, 0.0))])
        self.cn = np.concatenate([[0], np.cumsum(have.astype(np.int64))])
        self.n = n

    def window(self, end_day, w, min_n=None):
        """Mean of the daily means over the w days ending on end_day (inclusive)."""
        min_n = max(1, w // 5) if min_n is None else min_n
        end = np.asarray(end_day, np.int64) - self.first
        lo = np.clip(end - w + 1, 0, self.n)
        hi = np.clip(end + 1, 0, self.n)
        s = self.cv[hi] - self.cv[lo]
        c = self.cn[hi] - self.cn[lo]
        with np.errstate(invalid="ignore", divide="ignore"):
            return np.where(c >= min_n, s / np.maximum(c, 1), np.nan)

    def at(self, day):
        i = np.asarray(day, np.int64) - self.first
        ok = (i >= 0) & (i < self.n)
        out = np.full(len(i), np.nan)
        out[ok] = self.mean[i[ok]]
        return out


class LagTables:
    def __init__(self, ent, park, day, hour, w):
        """ent, park: integer codes; day: local date ordinals; hour: local hour; w: waits (minutes)."""
        self.ride, self.rh, self.park = {}, {}, {}
        w = np.asarray(w, np.float64)
        order = np.argsort(ent, kind="stable")
        e_sorted = ent[order]
        bounds = np.flatnonzero(np.diff(e_sorted)) + 1
        for grp in np.split(order, bounds):
            if not len(grp):
                continue
            e = int(ent[grp[0]])
            d, h, v = day[grp], hour[grp], w[grp]
            first = d.min()
            self.ride[e] = _Daily(first, d, v)
            for hh in np.unique(h):
                m = h == hh
                self.rh[(e, int(hh))] = _Daily(first, d[m], v[m])
        for p in np.unique(park):
            m = park == p
            self.park[int(p)] = _Daily(day[m].min(), day[m], w[m])

    def features(self, ent, park, day, hour, k):
        """One row per input: FEATURES, for forecasts made k days before day."""
        import warnings
        n = len(day)
        out = np.full((n, len(FEATURES)), np.nan, np.float32)
        k = np.broadcast_to(np.asarray(k, np.int64), (n,)).copy()
        o = day - k
        out[:, 0] = k
        for e, ix in _groups(ent):
            r = self.ride.get(int(e))
            if r is not None:
                for j, w in ((1, 1), (2, 3), (3, 7), (4, 28)):
                    out[ix, j] = r.window(o[ix], w)
                out[ix, 12] = r.window(day[ix] - 357, 15, 3)
        for (e, hh), ix in _groups(ent * 32 + hour, pair=True):
            t = self.rh.get((int(e), int(hh)))
            if t is None:
                continue
            for j, w in ((5, 1), (6, 7), (7, 28)):
                out[ix, j] = t.window(o[ix], w)
            with warnings.catch_warnings():
                warnings.simplefilter("ignore", RuntimeWarning)
                a = np.nanmean(np.stack([t.at(day[ix] - 7 * q) for q in range(1, 5)]), axis=0)
                b = np.nanmean(np.stack([t.at(day[ix] - 7 * q) for q in range(2, 6)]), axis=0)
            out[ix, 11] = np.where(k[ix] <= 7, a, b)
            out[ix, 13] = t.window(day[ix] - 357, 15, 3)
        for p, ix in _groups(park):
            t = self.park.get(int(p))
            if t is not None:
                for j, w in ((8, 1), (9, 7), (10, 28)):
                    out[ix, j] = t.window(o[ix], w)
        with np.errstate(invalid="ignore", divide="ignore"):
            out[:, 14] = out[:, 7] / out[:, 4]
        return out


def _groups(key, pair=False):
    """(value, row indices) for each distinct key, in one sort."""
    key = np.asarray(key, np.int64)
    order = np.argsort(key, kind="stable")
    ks = key[order]
    cuts = np.flatnonzero(np.diff(ks)) + 1
    for ix in np.split(order, cuts):
        if len(ix):
            v = int(key[ix[0]])
            yield ((v // 32, v % 32) if pair else v), ix
