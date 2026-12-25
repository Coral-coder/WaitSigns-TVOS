#!/bin/bash
# Runs before every TestFlight build: fetches the clean park maps (OpenStreetMap shapes, no labels)
# into Apple/Maps, which the app bundles. If the map servers are down the build goes on, and a park
# with no drawn map shows Apple Maps.
set -uo pipefail
mkdir -p Apple/Maps
# The Apple TV app has no park maps, so a build of it alone doesn't wait for them.
if [ "$(printf '%s' "${PLATFORMS:-all}" | tr '[:upper:]' '[:lower:]' | tr -d ' ')" = tvos ]; then
  echo "Apple TV only: no park maps needed."
  exit 0
fi
if ! python3 .github/scripts/park-maps.py Apple/Maps/ParkMaps.json .github/park-maps/last-good.json; then
  echo "::warning::Park maps could not be fetched; this build shows Apple Maps."
fi
ls -la Apple/Maps
# Read the maps back with the app's own decoder and drawing code, so a file the app can't read is caught here.
if [ -s Apple/Maps/ParkMaps.json ] && command -v swiftc >/dev/null; then
  swiftc -O -o /tmp/mapcheck Apple/Services/ParkMaps.swift Apple/Views/HeatField.swift .github/scripts/mapcheck/*.swift \
    && /tmp/mapcheck Apple/Maps/ParkMaps.json ${MAPCHECK_OUT:-} \
    || echo "::warning::The park maps did not pass the map check; see above."
fi
