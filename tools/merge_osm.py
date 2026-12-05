#!/usr/bin/env python3
"""Merge several Overpass JSON extracts into one (elements de-duplicated).
usage: merge_osm.py out.json in1.json in2.json ..."""
import json, sys

seen, head = {}, None
for p in sys.argv[2:]:
    d = json.load(open(p))
    if "remark" in d:
        print(f"{p}: {d['remark']}")
    head = head or {k: v for k, v in d.items() if k != "elements"}
    for e in d["elements"]:
        seen[(e["type"], e["id"])] = e
head["elements"] = list(seen.values())
json.dump(head, open(sys.argv[1], "w"))
print(f"{len(seen)} elements -> {sys.argv[1]}")
