#!/bin/bash
# Runs before every TestFlight build: fetches the clean park maps (OpenStreetMap shapes, no labels)
# into Apple/Maps, which the app bundles. If the map servers are down the build goes on, and a park
# with no drawn map shows Apple Maps.
set -uo pipefail
mkdir -p Apple/Maps
if ! python3 .github/scripts/park-maps.py Apple/Maps/ParkMaps.json; then
  echo "::warning::Park maps could not be fetched; this build shows Apple Maps."
fi
ls -la Apple/Maps
