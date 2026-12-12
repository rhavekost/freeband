.PHONY: harness test test-ui coverage ci

# The upstream standalone test programs (ios/tests/). Exit 0 = all pass.
harness:
	bash scripts/run-harnesses.sh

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

coverage:
	@echo "make coverage: added in Task 6"; exit 1

# What CI runs on every push (the UI plan runs separately: `make test-ui`).
ci: harness test
