"""Build-LiveCockpits.py [mesh stem ...] : puts the live instrument layer on the shipped kit cockpits. The last cockpit stage: run it after any other cockpit or weapon-rig build. Safe to re-run."""
import json, sys
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parent))
import livecockpits as lc


def one(path):
    data = path.read_bytes(); base = lc.still(data); out, receipt = lc.live(base)
    return path, out, receipt


if __name__ == '__main__':
    want = set(sys.argv[1:]); paths = [p for p in lc.cockpits() if not want or p.stem in want]; assert paths, 'no kit cockpit of that name'
    with ProcessPoolExecutor(6) as pool: done = list(pool.map(one, paths))
    records = lc.receipts()
    for path, out, receipt in done: path.write_bytes(out); records[path.relative_to(lc.ROOT).as_posix()] = receipt; print(path.stem, receipt['kit'], receipt['triangles'], 'triangles', receipt['instruments'])
    lc.RECEIPT.parent.mkdir(parents=True, exist_ok=True); lc.RECEIPT.write_text(json.dumps(dict(sorted(records.items())), indent=1) + '\n', newline='\n')
    for path, out, receipt in done: assert lc.digest(lc.still(out)) == lc.digest(lc.encode(lc.ogre.read_mesh(lc.still(out)))), path      # the undo round-trips
    print(len(done), 'cockpits')
