#!/bin/sh
# Prints `SIM=<xcodebuild destination>` for an available iPhone simulator (a "Pro" model of the
# newest iOS if there is one, the same shape the Makefile defaults to), so the workflow can append
# it to $GITHUB_ENV. Used by CI only; locally the Makefile default applies.
set -eu
xcrun simctl list devices available -j | python3 -c '
import json, re, sys
data = json.load(sys.stdin)["devices"]
best = None
for runtime, devices in data.items():
    m = re.search(r"\.iOS-(\d+(?:-\d+)*)$", runtime)
    if not m:
        continue
    version = tuple(int(p) for p in m.group(1).split("-"))
    for d in devices:
        name = d["name"]
        if name.startswith("iPhone") and "Duo" not in name and d.get("isAvailable", True):
            key = (version, name.endswith(" Pro"), name)
            if best is None or key > best[0]:
                best = (key, d["udid"])
if best is None:
    sys.exit("no available iPhone simulator")
print("SIM=platform=iOS Simulator,id=" + best[1])
'
