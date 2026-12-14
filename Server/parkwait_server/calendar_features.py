"""Day features shared by training and forecasting: weekday, season, US holidays and distance to them."""
from datetime import date, timedelta
from functools import lru_cache
from math import sin, cos, pi

import holidays as hol


@lru_cache(maxsize=64)
def _us(year: int):
    return hol.country_holidays("US", years=[year - 1, year, year + 1])


@lru_cache(maxsize=20000)
def day_features(d: date):
    us = _us(d.year)
    gap = 15
    name = us.get(d)
    for k in range(0, 15):
        if (d + timedelta(days=k)) in us or (d - timedelta(days=k)) in us:
            gap = k
            break
    doy = d.timetuple().tm_yday / 366.0
    # Christmas to New Year and the Thanksgiving week are the parks' busiest stretches.
    xmas = 1.0 if (d.month == 12 and d.day >= 20) or (d.month == 1 and d.day <= 2) else 0.0
    return {
        "weekday": d.weekday(),
        "doy_sin": sin(2 * pi * doy), "doy_cos": cos(2 * pi * doy),
        "holiday": 1.0 if name else 0.0,
        "holiday_gap": gap / 15.0,
        "xmas": xmas,
        "year": (d.year - 2015) / 10.0,
        "holiday_name": name,
    }
