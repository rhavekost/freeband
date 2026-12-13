"""Tests for scripts/coverage_gate.py (standard library only).

Run from the repository root:
  python3 -m unittest discover -s scripts -p 'test_*.py'
"""
import contextlib
import copy
import io
import json
import pathlib
import sys
import tempfile
import unittest

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))

import coverage_gate  # noqa: E402

SAMPLE = HERE / "fixtures" / "xccov-sample.json"
FLOORS = HERE / "coverage-floors.json"


def run_gate(report, floors=FLOORS):
    """Runs the gate on a report (a dict) and returns (exit code, stdout)."""
    with tempfile.TemporaryDirectory() as tmp:
        path = pathlib.Path(tmp) / "report.json"
        path.write_text(json.dumps(report))
        out = io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(io.StringIO()):
            code = coverage_gate.main(["--json-file", str(path), "--floors", str(floors)])
    return code, out.getvalue()


def sample():
    return json.loads(SAMPLE.read_text())


def set_file(report, suffix, covered, executable):
    for target in report["targets"]:
        for f in target["files"]:
            if f["path"].endswith(suffix):
                f["coveredLines"], f["executableLines"] = covered, executable
                return
    raise AssertionError(suffix)


class CoverageGateTests(unittest.TestCase):
    def test_layer_below_floor_fails(self):
        # The sample has Analytics at 85% (170 of 200 lines) against a floor of 90.
        code, out = run_gate(sample())
        self.assertEqual(code, 1)
        analytics = next(l for l in out.splitlines() if l.startswith("Analytics"))
        self.assertIn("170", analytics)
        self.assertIn("200", analytics)
        self.assertIn("85.0%", analytics)
        self.assertIn("FAIL", analytics)

    def test_all_enforced_layers_at_floor_pass(self):
        report = sample()
        set_file(report, "Analytics/B.swift", 90, 100)
        set_file(report, "Data/Store.swift", 80, 100)
        set_file(report, "Integrations/HealthExportPlan.swift", 85, 100)
        set_file(report, "Integrations/HealthExportService.swift", 70, 100)
        set_file(report, "App/AppModel.swift", 60, 100)
        code, out = run_gate(report)
        self.assertEqual(code, 0, out)

    def test_layer_percentage_comes_from_lines_not_from_file_percentages(self):
        # 1 of 1 line and 0 of 99 lines: the average of the file percentages is 50%, the layer is 1%.
        report = sample()
        set_file(report, "Analytics/A.swift", 1, 1)
        set_file(report, "Analytics/B.swift", 0, 99)
        _, out = run_gate(report)
        analytics = next(l for l in out.splitlines() if l.startswith("Analytics"))
        self.assertIn("1.0%", analytics)

    def test_unenforced_layer_reports_only(self):
        # With AppModel switched to report-only, at 0% against a floor of 60 it is listed as below its
        # floor and does not fail the gate.
        floors = json.loads(FLOORS.read_text())
        for layer in floors["layers"]:
            if layer["name"] == "AppModel":
                layer["enforce"] = False
        report = sample()
        set_file(report, "Analytics/B.swift", 90, 100)
        set_file(report, "Data/Store.swift", 80, 100)
        set_file(report, "Integrations/HealthExportPlan.swift", 85, 100)
        set_file(report, "Integrations/HealthExportService.swift", 70, 100)
        with tempfile.TemporaryDirectory() as tmp:
            path = pathlib.Path(tmp) / "floors.json"
            path.write_text(json.dumps(floors))
            code, out = run_gate(report, floors=path)
        self.assertEqual(code, 0, out)
        app = next(l for l in out.splitlines() if l.startswith("AppModel"))
        self.assertIn("0.0%", app)
        self.assertIn("below, not enforced", app)
        self.assertNotIn("FAIL", app)

    def test_enforced_app_model_below_its_floor_fails(self):
        report = sample()
        set_file(report, "Analytics/B.swift", 90, 100)
        set_file(report, "Data/Store.swift", 80, 100)
        set_file(report, "Integrations/HealthExportPlan.swift", 85, 100)
        set_file(report, "Integrations/HealthExportService.swift", 70, 100)
        set_file(report, "App/AppModel.swift", 59, 100)
        code, out = run_gate(report)
        self.assertEqual(code, 1)
        app = next(l for l in out.splitlines() if l.startswith("AppModel"))
        self.assertIn("FAIL", app)

    def test_enforced_export_service_below_its_floor_fails(self):
        report = sample()
        set_file(report, "Analytics/B.swift", 90, 100)
        set_file(report, "Data/Store.swift", 80, 100)
        set_file(report, "Integrations/HealthExportPlan.swift", 85, 100)
        set_file(report, "Integrations/HealthExportService.swift", 69, 100)
        code, out = run_gate(report)
        self.assertEqual(code, 1)
        service = next(l for l in out.splitlines() if l.startswith("ExportService"))
        self.assertIn("FAIL", service)

    def test_enforce_flag_decides(self):
        floors = json.loads(FLOORS.read_text())
        for layer in floors["layers"]:
            layer["enforce"] = layer["name"] == "Data"
        with tempfile.TemporaryDirectory() as tmp:
            path = pathlib.Path(tmp) / "floors.json"
            path.write_text(json.dumps(floors))
            code, _ = run_gate(sample(), floors=path)
        self.assertEqual(code, 1)  # Data is at 50% against 80, and now enforced

    def test_unmatched_file_listed_as_other(self):
        code, out = run_gate(sample())
        other = next(l for l in out.splitlines() if l.startswith("Other"))
        self.assertIn("200", other)  # TodayView.swift
        self.assertIn("not enforced", other)
        self.assertIn("Views/TodayView.swift", out)

    def test_file_outside_the_source_folder_is_listed_by_name_only(self):
        report = sample()
        for target in report["targets"]:
            if target["name"] == "Freeband.app":
                target["files"].append({"path": "/Users/someone/Library/Gen/Derived.swift", "name": "Derived.swift",
                                        "coveredLines": 1, "executableLines": 2, "lineCoverage": 0.5})
        _, out = run_gate(report)
        self.assertIn("Derived.swift  1/2", out)
        self.assertNotIn("/Users/", out)

    def test_overall_is_reported_not_enforced(self):
        _, out = run_gate(sample())
        overall = next(l for l in out.splitlines() if l.startswith("Overall"))
        # 697 of 1200 executable lines of Freeband.app (the test target is not counted)
        self.assertIn("697", overall)
        self.assertIn("1200", overall)
        self.assertIn("not enforced", overall)

    def test_only_the_app_target_counts(self):
        report = sample()
        for target in report["targets"]:
            if target["name"] != "Freeband.app":
                target["files"][0]["path"] = "/x/ios/Freeband/Analytics/Z.swift"
                target["files"][0]["coveredLines"] = 9999
                target["files"][0]["executableLines"] = 9999
        _, out = run_gate(report)
        self.assertNotIn("9999", out)

    def test_missing_app_target_is_an_error(self):
        report = sample()
        report["targets"] = [t for t in report["targets"] if t["name"] != "Freeband.app"]
        code, out = run_gate(report)
        self.assertEqual(code, 2)

    def test_enforced_layer_without_files_is_an_error(self):
        # A glob that matches nothing would otherwise read as a layer with nothing to cover.
        report = sample()
        for target in report["targets"]:
            target["files"] = [f for f in target["files"] if "KeyStore" not in f["path"]]
        code, out = run_gate(report)
        self.assertEqual(code, 1)
        keystore = next(l for l in out.splitlines() if l.startswith("KeyStore"))
        self.assertIn("no files", keystore)

    def test_floors_file_matches_the_agreed_floors(self):
        floors = json.loads(FLOORS.read_text())
        want = {"Protocol": (90, True), "Activity": (90, True), "Analytics": (90, True), "Data": (80, True),
                "KeyStore": (80, True), "ExportCore": (85, True), "ExportService": (70, True),
                "AppModel": (60, True), "BandLink": (0, False)}
        self.assertEqual({l["name"]: (l["floor"], l["enforce"]) for l in floors["layers"]}, want)
        self.assertEqual(floors["overall"], {"floor": 80, "enforce": False})

    def test_first_matching_layer_wins(self):
        # MiProtocol.swift matches Protocol only; Band/KeyStore.swift matches KeyStore only.
        layers = coverage_gate.load_floors(FLOORS)["layers"]
        self.assertEqual(coverage_gate.layer_of("Band/MiProtocolV1.swift", layers), "Protocol")
        self.assertEqual(coverage_gate.layer_of("Band/KeyStore.swift", layers), "KeyStore")
        self.assertIsNone(coverage_gate.layer_of("Views/TodayView.swift", layers))


if __name__ == "__main__":
    unittest.main()
