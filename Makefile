.PHONY: harness test test-ui coverage ci hooks

# A check that the upstream sources the Swift ports were copied from are unchanged (manifest), the upstream
# standalone test programs (ios/tests/) with their counts compared to the committed ones (port parity),
# a check that the Python-generated test fixtures are fresh, the coverage gate's own tests, then the commit
# hook's test. Exit 0 = all pass.
harness:
	bash scripts/check-upstream-sources.sh
	bash scripts/run-harnesses.sh --check-parity
	bash scripts/check-fixtures-fresh.sh
	python3 -m unittest discover -s scripts -p 'test_*.py'
	sh scripts/hooks/test-pre-commit.sh

# Simulator for the XCTest targets; override with `make test SIM='platform=iOS Simulator,name=iPhone 17'`.
SIM ?= platform=iOS Simulator,name=iPhone 18 Pro

# Extra xcodebuild arguments; CI sets CODE_SIGNING_ALLOWED=NO (the runner has no certificates).
XCODEBUILD_FLAGS ?=

# Unit test plan (FreebandTests only; the scheme default, so Cmd-U in Xcode runs the same).
test:
	cd ios && rm -rf build/Unit.xcresult && xcodegen generate && xcodebuild test -scheme Freeband -testPlan Unit -destination "$(SIM)" -resultBundlePath build/Unit.xcresult $(XCODEBUILD_FLAGS)

# Full test plan: unit tests plus the UI tests.
test-ui:
	cd ios && rm -rf build/Full.xcresult && xcodegen generate && xcodebuild test -scheme Freeband -testPlan Full -destination "$(SIM)" -resultBundlePath build/Full.xcresult $(XCODEBUILD_FLAGS)

# The unit tests, then the per-layer coverage gate on their result bundle (scripts/coverage-floors.json
# holds the floors; exit 1 when an enforced layer is below its floor).
coverage: test
	python3 scripts/coverage_gate.py ios/build/Unit.xcresult

# What CI runs on every push (the UI plan runs separately: `make test-ui`).
ci: harness coverage

# Installs the pre-commit hook that keeps real band recordings (ios/FreebandTests/LocalRecordings/) out of
# commits. A symlink in .git/hooks, so a global core.hooksPath chain still runs it.
hooks:
	sh scripts/install-hooks.sh
