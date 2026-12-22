#!/bin/bash
# Checks that every user-facing string in the source is translated, that no
# translation is left over, and that placeholders match the English text.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/screenroom-localization.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/strings" "$WORK/objects"

cd "$WORK/objects"
xcrun swiftc -c -Onone -j4 -parse-as-library -swift-version 5 -module-name Screenroom \
    -sdk "$(xcrun --sdk macosx --show-sdk-path)" -target "$(uname -m)-apple-macos15.0" \
    -emit-localized-strings -emit-localized-strings-path "$WORK/strings" \
    "$ROOT"/Sources/Screenroom/*.swift

python3 -I - "$WORK/strings" "$ROOT/Resources" <<'PY'
import json, pathlib, re, subprocess, sys

used = set()
for path in pathlib.Path(sys.argv[1]).glob("*.stringsdata"):
    for entries in json.loads(path.read_text()).get("tables", {}).values():
        used.update(entry["key"] for entry in entries)
if not used:
    sys.exit("No strings were extracted from the source.")

placeholder = re.compile(r"%(?:\d+\$)?(@|lld)")
failed = False
for table in sorted(pathlib.Path(sys.argv[2]).glob("*.lproj/Localizable.strings")):
    if table.parent.name == "en.lproj":
        continue
    translated = json.loads(subprocess.check_output(["plutil", "-convert", "json", "-o", "-", str(table)]))
    problems = [f"missing: {key!r}" for key in sorted(used - translated.keys())]
    problems += [f"unused: {key!r}" for key in sorted(translated.keys() - used)]
    problems += [f"placeholders differ: {key!r}" for key, text in translated.items()
                 if sorted(placeholder.findall(key)) != sorted(placeholder.findall(text))]
    for problem in problems:
        print(f"{table.parent.name}: {problem}", file=sys.stderr)
    failed = failed or bool(problems)
    print(f"{table.parent.name}: {len(translated)} of {len(used)} strings translated.")
sys.exit(failed)
PY
