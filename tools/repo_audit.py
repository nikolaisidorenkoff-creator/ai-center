#!/usr/bin/env python3
"""Repository security & reliability audit CLI (used by CI guardian and worker)."""
import argparse
import json
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "hub"))
from aimon_worker import audit_directory  # noqa: E402


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--path", default=ROOT)
    ap.add_argument("--out", default="")
    ap.add_argument("--fail-on", default="critical,high")
    args = ap.parse_args()

    rep = audit_directory(os.path.abspath(args.path))
    fail_levels = set(x.strip() for x in args.fail_on.split(",") if x.strip())
    blocking = [f for f in rep["findings"] if f["severity"] in fail_levels]
    rep["blocking_count"] = len(blocking)
    rep["audit_ok"] = len(blocking) == 0

    if args.out:
        with open(args.out, "w", encoding="utf-8") as f:
            json.dump(rep, f, ensure_ascii=False, indent=2)

    print("Files: %d (text scanned: %d) | counts: %s" % (rep["files_total"], rep["text_files_scanned"], rep["counts"]))
    for f in rep["findings"][:40]:
        print("  [%s] %s:%d - %s" % (f["severity"], f["file"], f["line"], f["issue"]))
    print("AUDIT_OK=%s" % rep["audit_ok"])
    sys.exit(0 if rep["audit_ok"] else 1)


if __name__ == "__main__":
    main()
