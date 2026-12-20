#!/usr/bin/env python3
"""Summarise one llama-bench CSV (-o csv) as a single line: pp and tg mean +/- stddev."""
import csv
import sys

label, model, path = sys.argv[1:4]
res = {}
try:
    with open(path, newline="") as fh:
        for row in csv.DictReader(fh):
            kind = "pp" if int(row["n_prompt"]) else "tg"
            res[kind] = f'{float(row["avg_ts"]):.1f}±{float(row["stddev_ts"]):.1f}'
except Exception as exc:  # report and continue; the .err file next to the CSV has the cause
    res["err"] = str(exc)[:60]
print(f"{label:16s} | {model:28s} | pp {res.get('pp', 'FAIL'):12s} | tg {res.get('tg', 'FAIL')}", flush=True)
