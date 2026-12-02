#!/usr/bin/env bash
# Publishes the checksums the download fixture's catalog claims.
#
# A loose JSON story pack is trusted by its digest: the catalog must publish the sha256 of the
# story.json it points at (ADR-0014). Edit a file under tests/fixtures/remote/stories/ and this
# script rewrites the digests so tools/download_smoke.sh tests the real rule instead of a number
# that drifted.
#
#   tools/fixture_checksums.sh          rewrite tests/fixtures/remote/catalog.json
#   tools/fixture_checksums.sh --check  exit non-zero if a published digest no longer matches
#
# Two entries are left exactly as authored: the one whose digest is deliberately wrong, and the
# one whose id is not a folder name (it is refused before any file is read).
set -uo pipefail

cd "$(dirname "$0")/.."

python3 - "$@" tests/fixtures/remote <<'PY'
import hashlib
import json
import pathlib
import re
import sys

args = [arg for arg in sys.argv[1:] if arg != "--"]
check_only = "--check" in args
fixture_args = [arg for arg in args if arg != "--check"]
root = pathlib.Path(fixture_args[0] if fixture_args else "tests/fixtures/remote")

WRONG_DIGEST_ID = "fixture_bad_checksum"
STORY_ID = re.compile(r"[a-z0-9][a-z0-9_-]{0,31}")

catalog_path = root / "catalog.json"
catalog = json.loads(catalog_path.read_text())

drifted: list[str] = []
rewritten: list[str] = []

for entry in catalog["stories"]:
    entry_id = str(entry.get("id", ""))
    if entry_id == WRONG_DIGEST_ID or not STORY_ID.fullmatch(entry_id):
        continue
    if str(entry.get("pack", "")) == "pck":
        continue
    if "checksum_sha256" not in entry:
        # An entry that publishes no digest stays that way: it is the fixture that proves a
        # missing checksum is refused rather than waved through.
        continue
    story = root / str(entry.get("base_url", "")) / "story.json"
    if not story.is_file():
        drifted.append(f"{entry_id}: no story.json at {story}")
        continue
    digest = hashlib.sha256(story.read_bytes()).hexdigest()
    if entry.get("checksum_sha256") == digest:
        continue
    drifted.append(entry_id)
    if not check_only:
        entry["checksum_sha256"] = digest
        rewritten.append(entry_id)

if not check_only:
    catalog_path.write_text(json.dumps(catalog, indent=2) + "\n")

if check_only:
    if drifted:
        print("fixture checksums drifted: " + ", ".join(drifted))
        print("run tools/fixture_checksums.sh and commit the result")
        sys.exit(1)
    print("fixture checksums match the files they publish")
    sys.exit(0)

print("published digests written for: " + (", ".join(rewritten) if rewritten else "nothing (already correct)"))
PY
code=$?

exit $code