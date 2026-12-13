#!/usr/bin/env python3
"""Per-layer code-coverage gate for the Freeband unit tests (standard library only).

  python3 scripts/coverage_gate.py ios/build/Unit.xcresult
  python3 scripts/coverage_gate.py --json-file report.json     # a saved `xccov view --report --json`

Reads the report that `xcrun xccov view --report --json <xcresult>` prints, takes the files of the app
target, assigns each one to a layer by its path under ios/Freeband/ (the globs of coverage-floors.json)
and prints, per layer: covered lines, executable lines, percentage and floor. A layer's percentage is
covered / executable summed over its files, never an average of file percentages. Files that match no
layer are listed as "Other": reported, never enforced.

Exit status: 0 every enforced layer is at or above its floor; 1 an enforced layer is below its floor (or
has no files at all, which means its globs match nothing); 2 the report or the floors file is unusable.
"""
import argparse
import fnmatch
import json
import pathlib
import subprocess
import sys

DEFAULT_FLOORS = pathlib.Path(__file__).resolve().parent / "coverage-floors.json"


class GateError(Exception):
    """The input cannot be used (exit status 2)."""


def load_floors(path):
    try:
        floors = json.loads(pathlib.Path(path).read_text())
        for layer in floors["layers"]:
            layer["name"], layer["floor"], layer["enforce"], layer["globs"]
        floors["target"], floors["sourceRoot"], floors["overall"]["floor"], floors["overall"]["enforce"]
    except (OSError, ValueError, KeyError, TypeError) as error:
        raise GateError(f"cannot use floors file {path}: {error!r}")
    return floors


def read_report(xcresult=None, json_file=None):
    """The xccov report as a dict, from a saved JSON file or by running xccov on an .xcresult."""
    if json_file:
        try:
            return json.loads(pathlib.Path(json_file).read_text())
        except (OSError, ValueError) as error:
            raise GateError(f"cannot read {json_file}: {error}")
    result = subprocess.run(["xcrun", "xccov", "view", "--report", "--json", str(xcresult)],
                            capture_output=True, text=True)
    if result.returncode != 0:
        raise GateError(f"xccov failed on {xcresult}: {result.stderr.strip() or result.stdout.strip()}")
    try:
        return json.loads(result.stdout)
    except ValueError as error:
        raise GateError(f"xccov printed no JSON for {xcresult}: {error}")


def relative_path(path, source_root):
    """`path` relative to the app's source folder, or None for a file outside it."""
    marker = "/" + source_root.strip("/") + "/"
    index = path.rfind(marker)
    return None if index < 0 else path[index + len(marker):]


def layer_of(relative, layers):
    for layer in layers:
        if any(fnmatch.fnmatchcase(relative, glob) for glob in layer["globs"]):
            return layer["name"]
    return None


def app_files(report, target):
    for entry in report.get("targets", []):
        if entry.get("name") == target:
            return entry.get("files", [])
    raise GateError(f"no target named {target} in the report (found: "
                    f"{', '.join(t.get('name', '?') for t in report.get('targets', [])) or 'none'})")


def tally(files, floors):
    """{layer name: [covered, executable, file count]} for every layer, plus 'Other' and 'Overall'."""
    totals = {layer["name"]: [0, 0, 0] for layer in floors["layers"]}
    totals["Other"] = [0, 0, 0]
    totals["Overall"] = [0, 0, 0]
    others = []
    for f in files:
        relative = relative_path(f["path"], floors["sourceRoot"])
        # A file outside the source folder is shown by its name only: its absolute path would put
        # the machine's home folder into CI logs.
        shown = relative if relative is not None else pathlib.PurePosixPath(f["path"]).name
        name = (layer_of(relative, floors["layers"]) if relative is not None else None) or "Other"
        if name == "Other":
            others.append((shown, f["coveredLines"], f["executableLines"]))
        for key in (name, "Overall"):
            totals[key][0] += f["coveredLines"]
            totals[key][1] += f["executableLines"]
            totals[key][2] += 1
    return totals, others


def percent(covered, executable):
    return 100.0 * covered / executable if executable else 0.0


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("xcresult", nargs="?", help="the .xcresult bundle of the test run")
    parser.add_argument("--json-file", help="a saved `xccov view --report --json` output instead of an .xcresult")
    parser.add_argument("--floors", default=str(DEFAULT_FLOORS), help="floors file (default: coverage-floors.json)")
    args = parser.parse_args(argv)
    if bool(args.xcresult) == bool(args.json_file):
        parser.error("give either an .xcresult or --json-file")

    try:
        floors = load_floors(args.floors)
        files = app_files(read_report(args.xcresult, args.json_file), floors["target"])
        totals, others = tally(files, floors)
    except GateError as error:
        print(f"coverage gate: {error}", file=sys.stderr)
        return 2
    except KeyError as error:
        print(f"coverage gate: a file entry of the report lacks {error}", file=sys.stderr)
        return 2

    rows = [(layer["name"], layer["floor"], layer["enforce"]) for layer in floors["layers"]]
    rows.append(("Overall", floors["overall"]["floor"], floors["overall"]["enforce"]))
    rows.append(("Other", None, False))
    failed = []
    print(f"{'Layer':<14}{'Covered':>9}{'Executable':>12}{'Percent':>9}{'Floor':>7}  Status")
    for name, floor, enforce in rows:
        covered, executable, count = totals[name]
        pct = percent(covered, executable)
        if name == "Other":
            status = f"{count} files, not enforced"
        elif count == 0:
            status = "FAIL: no files match this layer's globs" if enforce else "no files, not enforced"
            if enforce:
                failed.append(name)
        elif pct >= floor:
            status = "ok" if enforce else "ok, not enforced"
        elif enforce:
            status = "FAIL"
            failed.append(name)
        else:
            status = "below, not enforced"
        floor_text = "" if floor is None else f"{floor}%"
        print(f"{name:<14}{covered:>9}{executable:>12}{pct:>8.1f}%{floor_text:>7}  {status}")
        if name == "Other" and others:
            for relative, c, e in sorted(others, key=lambda item: item[0]):
                print(f"    {relative}  {c}/{e}")
        if count == 0 and enforce and name != "Overall":
            print(f"{'':<14}(the {name} layer found no files; check its globs)", file=sys.stderr)
    if failed:
        print(f"\ncoverage gate FAILED: {', '.join(failed)} below the floor", file=sys.stderr)
        return 1
    print("\ncoverage gate passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
