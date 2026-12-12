#!/usr/bin/env python3
"""Saves from the last Workshop build still load in the current scripts (BZR #1312).

For every mission fixture that exists both now and at the last commit in Shipping/workshop_releases.json, the
mission runs offline in its mock world at that commit (scripts and fixture from `git archive`), its Save() is
written out, and the current script Load()s it in a fresh mock world and runs on. A Lua error, a Save() holding
something the engine cannot serialize, or a fixture that fails to run fails the test. Engine-side save data
(objects, AI, terrain) is outside the mocks: a real .sav corpus is the offline half of the issue.
Needs the full git history (CI checks out with fetch-depth 0). LUA overrides the interpreter (default lua5.1).
"""
from pathlib import Path
import json
import os
import shlex
import subprocess
import sys
import tarfile
import tempfile
import io

ROOT = Path(__file__).resolve().parents[2]
DRIVER = ROOT / "Tools/MissionTests/CrossVersionSaveDriver.lua"
SECONDS = os.environ.get("CR_SAVE_SECONDS", "150")  # 600 fixture ticks of 0.25 s
LUA = shlex.split(os.environ.get("LUA", "lua5.1"))
FIXTURE_DIRS = ("Tools/MissionTests", "Tools/CoopCampaignTests")


def git(*args, **kw):
    return subprocess.run(["git", "-C", str(ROOT), *args], check=True, capture_output=True, **kw).stdout


releases = json.loads((ROOT / "Shipping/workshop_releases.json").read_text(encoding="utf-8-sig"))["releases"]
assert releases, "workshop_releases.json lists at least one upload"
for row in releases:
    assert len(row["commit"]) == 40 and isinstance(row["confirmed"], bool) and row["build"], row
baseline = releases[-1]
commit = baseline["commit"]
if subprocess.run(["git", "-C", str(ROOT), "cat-file", "-e", commit + "^{commit}"], capture_output=True).returncode:
    sys.exit(f"baseline commit {commit} is not in this clone: fetch the full history (fetch-depth 0)")

fixtures = sorted(p.relative_to(ROOT).as_posix() for d in FIXTURE_DIRS for p in (ROOT / d).glob("*Fixture.lua"))
old_files = set(git("ls-tree", "-r", "--name-only", commit, "--", *FIXTURE_DIRS).decode().split())
shared = [f for f in fixtures if f in old_files]
assert shared, "the baseline has mission fixtures"

failures = []
with tempfile.TemporaryDirectory() as tmp:
    old = Path(tmp) / "baseline"
    old.mkdir()
    with tarfile.open(fileobj=io.BytesIO(git("archive", "--format=tar", commit, "Scripts", "Tools"))) as tar:
        if hasattr(tarfile, "data_filter"):
            tar.extractall(old, filter="data")
        else:
            tar.extractall(old)
    for fixture in shared:
        state = Path(tmp) / (Path(fixture).stem + ".save.lua")
        for mode, cwd in (("save", old), ("load", ROOT)):
            run = subprocess.run([*LUA, str(DRIVER), mode, fixture, SECONDS, str(state)], cwd=cwd,
                                 capture_output=True, text=True, timeout=600)
            if run.returncode:
                tail = (run.stderr or run.stdout).strip().splitlines()[:3]
                failures.append(f"{fixture} ({mode} at {'the baseline' if mode == 'save' else 'HEAD'}): "
                                + " | ".join(tail))
                break

note = "" if baseline["confirmed"] else " (commit not yet confirmed by the owner)"
if failures:
    print(f"Saves from {baseline['build']} ({commit[:10]}){note} that the current scripts cannot load:", file=sys.stderr)
    for line in failures:
        print("  " + line, file=sys.stderr)
    sys.exit(1)
print(f"cross-version saves: {len(shared)} missions saved at {baseline['build']} ({commit[:10]}){note} "
      f"load and run {SECONDS} s in the current scripts")
