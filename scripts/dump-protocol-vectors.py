"""Writes ios/FreebandTests/Fixtures/protocol/expected-vectors.json: the `want` table of
ios/tests/protocol/check_vectors.py, which computes every vector independently of Swift (cryptography's
AES-CCM and P-256, hashlib, struct). The unit-test harness (ProtocolHarness) compares Swift's vectors
with it. Swift's output is never copied into it.

check_vectors.py is run, not copied: its source is executed with an empty JSON object on stdin, so its
final comparison finds everything missing and exits 1; only `want` is taken from it. ios/tests/ is
not touched.

Run (repository root):
  uv run -q --no-project --with cryptography python3 -I scripts/dump-protocol-vectors.py [OUTPUT]

OUTPUT defaults to the committed fixture; scripts/check-fixtures-fresh.sh passes a temporary path.
"""
import contextlib
import io
import json
import pathlib
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
SOURCE = ROOT / "ios/tests/protocol/check_vectors.py"
OUT = pathlib.Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else ROOT / "ios/FreebandTests/Fixtures/protocol/expected-vectors.json"

namespace = {"__name__": "check_vectors"}
real_stdin = sys.stdin
sys.stdin = io.StringIO("{}")
try:
    with contextlib.redirect_stdout(io.StringIO()):
        try:
            exec(compile(SOURCE.read_text(), str(SOURCE), "exec"), namespace)
        except SystemExit:
            pass
finally:
    sys.stdin = real_stdin

want = namespace["want"]
OUT.parent.mkdir(parents=True, exist_ok=True)
OUT.write_text(json.dumps(want, indent=2, sort_keys=True, ensure_ascii=False) + "\n", encoding="utf-8")
print(f"wrote {len(want)} vectors to {OUT}")
