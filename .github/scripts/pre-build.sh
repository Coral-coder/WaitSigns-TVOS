#!/bin/bash
# Runs before every TestFlight build: fetches the clean park maps (OpenStreetMap shapes, no labels)
# into Apple/Maps, which the app bundles. A build without them stops here.
set -euo pipefail
mkdir -p Apple/Maps
python3 .github/scripts/park-maps.py Apple/Maps/ParkMaps.json
ls -la Apple/Maps
