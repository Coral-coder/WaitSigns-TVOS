#!/usr/bin/env python3
"""Fetches clean park map shapes from OpenStreetMap (via Overpass) at build time and writes them
for the app to draw: water, green, plazas, paths, rails, buildings and the park outline, with no
names or labels. The data is OpenStreetMap's, under the ODbL; the app shows the credit.

Usage: park-maps.py OUT.json [LAST_GOOD.json]

The public map servers often fail. A park they don't return this time is taken from LAST_GOOD.json (the
last full fetch, kept in the repo), so a build never loses a park it had before.
"""
import json, math, sys, time, urllib.parse, urllib.request

ENDPOINTS = ["https://overpass-api.de/api/interpreter", "https://overpass.private.coffee/api/interpreter",
             "https://overpass.kumi.systems/api/interpreter"]
# Wide boxes (south, west, north, east) around the resorts; every theme park inside is drawn.
AREAS = [
    (28.33, -81.62, 28.45, -81.50),   # Walt Disney World
    (28.42, -81.49, 28.49, -81.43),   # Universal Orlando
]
SCALE = 1e6  # coordinates stored as whole micro-degrees from the map's corner


def overpass(q):
    last = None
    for attempt in range(6):
        for url in ENDPOINTS:
            try:
                req = urllib.request.Request(url, data=urllib.parse.urlencode({"data": q}).encode(),
                                             headers={"User-Agent": "ParkPulse-build/1.0"})
                with urllib.request.urlopen(req, timeout=240) as r:
                    return json.load(r)
            except Exception as e:  # try the next server, then again after a pause
                last = e
                print(f"  {url}: {e}", file=sys.stderr)
        time.sleep(20 * (attempt + 1))
    raise RuntimeError(f"Overpass unreachable: {last}")


def rings_of(el):
    """Closed rings for a way or a multipolygon relation: (outer rings, inner rings)."""
    if el["type"] == "way":
        g = [(p["lat"], p["lon"]) for p in el.get("geometry", [])]
        return ([g] if len(g) > 3 and g[0] == g[-1] else []), []
    outer, inner = [], []
    for role, dest in (("outer", outer), ("inner", inner)):
        segs = [[(p["lat"], p["lon"]) for p in m.get("geometry", [])]
                for m in el.get("members", []) if m.get("type") == "way" and m.get("role", "outer") == role]
        dest.extend(stitch([s for s in segs if len(s) > 1]))
    return outer, inner


def stitch(segs):
    """Joins way pieces end to end into closed rings."""
    rings, segs = [], [list(s) for s in segs]
    while segs:
        ring = segs.pop()
        changed = True
        while ring[0] != ring[-1] and changed:
            changed = False
            for i, s in enumerate(segs):
                if s[0] == ring[-1]: ring += s[1:]
                elif s[-1] == ring[-1]: ring += s[-2::-1]
                elif s[-1] == ring[0]: ring = s[:-1] + ring
                elif s[0] == ring[0]: ring = s[:0:-1] + ring
                else: continue
                segs.pop(i); changed = True
                break
        if len(ring) > 3 and ring[0] == ring[-1]:
            rings.append(ring)
    return rings


def area_m2(ring):
    lat0 = math.radians(sum(p[0] for p in ring) / len(ring))
    xs = [p[1] * 111320 * math.cos(lat0) for p in ring]
    ys = [p[0] * 110540 for p in ring]
    return abs(sum(xs[i] * ys[i + 1] - xs[i + 1] * ys[i] for i in range(len(ring) - 1))) / 2


def kind(t):
    if t.get("natural") == "water" or t.get("waterway") == "riverbank" or t.get("water"):
        return "water"
    if t.get("building"):
        return "building"
    if t.get("area:highway") or (t.get("highway") in ("pedestrian", "footway", "service") and t.get("area") == "yes") \
            or t.get("place") == "square":
        return "plaza"
    if t.get("railway"):
        return "rail"
    if t.get("highway"):
        return "path"
    return "green"


def main(out, last_good=None):
    parks = []
    for (s, w, n, e) in AREAS:
        bb = f"{s},{w},{n},{e}"
        try:
            found = overpass(f'[out:json][timeout:120];(way["tourism"="theme_park"]({bb});relation["tourism"="theme_park"]({bb}););out geom;')
        except RuntimeError as e:
            print(f"Park outlines in {bb}: skipped, {e}", file=sys.stderr)
            continue
        for el in found.get("elements", []):
            outer, _ = rings_of(el)
            if not outer:
                continue
            big = max(outer, key=area_m2)
            if area_m2(big) < 150_000:  # skip small play areas
                continue
            name = el.get("tags", {}).get("name", "Theme park")
            lats = [p[0] for p in big]; lons = [p[1] for p in big]
            pad_lat = (max(lats) - min(lats)) * 0.04; pad_lon = (max(lons) - min(lons)) * 0.04
            ps, pn = min(lats) - pad_lat, max(lats) + pad_lat
            pw, pe = min(lons) - pad_lon, max(lons) + pad_lon
            parks.append({"name": name, "s": ps, "w": pw, "n": pn, "e": pe, "outline": outer})
            print(f"{name}: {area_m2(big) / 1e6:.2f} km2", file=sys.stderr)
        time.sleep(3)

    # A resort mapped as one big theme park (Walt Disney World, Universal Orlando) holds the real parks: drop it.
    def holds(a, b):
        cy, cx = (b["s"] + b["n"]) / 2, (b["w"] + b["e"]) / 2
        return a is not b and a["s"] <= cy <= a["n"] and a["w"] <= cx <= a["e"] and \
            (a["n"] - a["s"]) * (a["e"] - a["w"]) > (b["n"] - b["s"]) * (b["e"] - b["w"])
    dropped = [p["name"] for p in parks if any(holds(p, q) for q in parks)]
    parks = [p for p in parks if p["name"] not in dropped]
    print(f"Dropped resort outlines: {dropped}", file=sys.stderr)

    result = []
    for p in parks:
        bb = f'{p["s"]},{p["w"]},{p["n"]},{p["e"]}'
        # Three smaller queries per park; one big one times out on the busy public servers.
        parts = [
            f'''way["natural"~"^(water|wood|scrub|grassland|wetland)$"]({bb});
          relation["natural"~"^(water|wood|scrub|wetland)$"]({bb});
          way["waterway"="riverbank"]({bb});
          way["landuse"~"^(grass|forest|meadow|recreation_ground|village_green|flowerbed)$"]({bb});
          way["leisure"~"^(park|garden)$"]({bb});''',
            f'''way["building"]({bb});
          relation["building"]({bb});''',
            f'''way["highway"~"^(footway|pedestrian|path|steps|service|living_street|cycleway|track)$"]({bb});
          way["area:highway"]({bb});
          way["railway"~"^(narrow_gauge|monorail|rail|light_rail|miniature)$"]({bb});''',
        ]
        data = {"elements": []}
        try:
            for part in parts:
                data["elements"] += overpass(f"[out:json][timeout:180];({part});out geom;").get("elements", [])
                time.sleep(2)
        except RuntimeError as e:
            # Skip this park; the app shows Apple Maps for a park with no drawn map.
            print(f'{p["name"]}: skipped, {e}', file=sys.stderr)
            continue
        def xy(pt):
            return [round((pt[1] - p["w"]) * SCALE), round((p["n"] - pt[0]) * SCALE)]
        def flat(ring):
            return [c for pt in ring for c in xy(pt)]
        moved = {}
        layers = {"water": [], "green": [], "plaza": [], "building": [], "path": [], "service": [], "rail": []}
        for el in data.get("elements", []):
            t = el.get("tags", {})
            k = kind(t)
            if k in ("path", "rail") and el["type"] == "way" and not (k == "path" and t.get("area") == "yes"):
                line = [(g["lat"], g["lon"]) for g in el.get("geometry", [])]
                if len(line) > 1:
                    key = "service" if t.get("highway") == "service" else k
                    layers[key].append(flat(line))
                continue
            if k == "rail":
                moved["rail areas skipped"] = moved.get("rail areas skipped", 0) + 1
                continue  # a railway area (a station yard) is not drawn
            outer, inner = rings_of(el)
            if not outer:
                continue
            # A path drawn as an area (a walkway square) is a plaza; the path layer holds only lines.
            if k == "path":
                moved["path areas made plazas"] = moved.get("path areas made plazas", 0) + 1
            layers["plaza" if k == "path" else k].append([flat(r) for r in outer] + [flat(r) for r in inner])
        counts = {k: len(v) for k, v in layers.items()}
        print(f'{p["name"]}: {counts} {moved or ""}', file=sys.stderr)
        result.append({"name": p["name"], "s": p["s"], "w": p["w"], "n": p["n"], "e": p["e"],
                       "outline": [flat(r) for r in p["outline"]], "layers": layers})
        time.sleep(3)

    if last_good:
        try:
            with open(last_good) as f:
                kept = json.load(f).get("parks", [])
        except (OSError, ValueError) as e:
            kept = []
            print(f"No saved park maps: {e}", file=sys.stderr)
        have = {r["name"] for r in result}
        for k in kept:
            if k["name"] not in have:
                result.append(k)
                print(f'{k["name"]}: not fetched this time, using the saved copy', file=sys.stderr)

    if not result or sum(len(r["layers"]["path"]) for r in result) < 50:
        raise SystemExit("Too little map data came back; not writing the park maps.")
    with open(out, "w") as f:
        json.dump({"credit": "Map data © OpenStreetMap contributors",
                   "fetched": time.strftime("%Y-%m-%d", time.gmtime()), "scale": SCALE, "parks": result},
                  f, separators=(",", ":"))
    print(f"Wrote {out}: {len(result)} parks", file=sys.stderr)


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else None)
