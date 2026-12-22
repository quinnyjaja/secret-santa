#!/bin/sh
# Serves the browser tests. Run this from the tests folder, then open the printed address.
# The tests load ../index.html (copied as app.html) and use an in-memory fake of the backend,
# so they need no database, no network and no Google account.
set -e
D=$(mktemp -d)
cp ../index.html "$D/app.html"
cp e2e.html "$D/e2e.html"
echo "Open http://127.0.0.1:8765/e2e.html  (the tab title turns into DONE n/n when finished, about 2 minutes)"
echo "Press Ctrl+C to stop."
python3 -m http.server 8765 --bind 127.0.0.1 --directory "$D"
