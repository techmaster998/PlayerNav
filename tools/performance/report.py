"""Offline summary for PlayerNav and FrameProbe TSV files. Standard library only."""
import argparse
import csv
from collections import Counter
from math import ceil
from pathlib import Path
import re

def summarize(path):
    with path.open(encoding="utf-8-sig", newline="") as handle:
        rows = list(csv.reader(handle, delimiter="\t"))
    if not rows:
        raise ValueError("empty input")
    print(path.name)
    if rows[0][0] == "epoch":
        header = rows.pop(0)
        if not rows or any(len(row) != len(header) for row in rows):
            raise ValueError("empty or incomplete capture")
        data = [dict(zip(header, row)) for row in rows]
        print("version", data[0]["version"], "intervals", len(data))
        for field in ("gap_ms", "total_ms", "gui_ms", "worker_ms", "bind_ms", "other_ms", "warm_ms"):
            if data[0]["phase"] == "observer" and field != "gap_ms":
                continue
            v = sorted(float(r[field]) for r in data)
            print(f"{field:12} mean {sum(v)/len(v):8.3f}  p50/p95/p99/max",
                  *(f"{v[ceil(len(v)*q)-1]:.3f}" for q in (.5,.95,.99,1)))
        print("gap counts", {n:sum(float(r["gap_ms"]) >= n for r in data) for n in (50,100,250)})
        slow = [r for r in data if float(r["gap_ms"]) >= 100 and r["phase"] in ("planning","following")]
        if data[0]["phase"] != "observer":
            print("100ms+ gaps with under 10ms measured PN work",
                  sum(float(r["total_ms"]) < 10 for r in slow))
            print("worst gaps (epoch, gap, phase, worker, total, largest measured component)")
            for r in sorted(data, key=lambda r:float(r["gap_ms"]), reverse=True)[:8]:
                k = max(header[3:8], key=lambda key:float(r[key]))
                print(*(r[f] for f in ("epoch","gap_ms","phase","worker","total_ms")), k, r[k])
    else:
        groups = {}
        for row in rows:
            if len(row)<4 or row[2] not in ("PERF","MESH_WARM","ROUTE_RESUME"):
                continue
            if row[2]!="PERF":
                print(row[1],row[2],row[3])
                continue
            fields = dict(re.findall(r"(\w+)=([^ ]+)",row[3]))
            groups.setdefault(fields["mode"],[]).append(fields)
        if not groups:
            raise ValueError("no PERF samples")
        for mode, windows in groups.items():
            n = sum(int(w["frames"]) for w in windows)
            mean = sum(int(w["frames"])*float(w["mean_callback_ms"]) for w in windows)/n
            print(mode, "frames", n, "mean_ms", round(mean,3), "peak_ms",
                  max(float(w["max_callback_ms"]) for w in windows), "max_gap_ms",
                  max(float(w["max_frame_interval_ms"]) for w in windows))
            print("five-second windows (max callback >=10ms, max gap >=100ms)",
                  Counter((float(w["max_callback_ms"])>=10, float(w["max_frame_interval_ms"])>=100)
                          for w in windows))

if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("files", nargs="+", type=Path)
    for path in parser.parse_args().files:
        try:
            summarize(path)
        except (ValueError, OSError, KeyError, csv.Error, ZeroDivisionError) as e:
            parser.error(f"{path}: {e}")
