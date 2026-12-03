"""Summarises a prof-collect.sh results file: per label, the mean of its windows.
Usage: python3 -I tools/prof-analyze.py <results file> [baseline label]"""
import re
import sys
from collections import defaultdict

path = sys.argv[1]
base = sys.argv[2] if len(sys.argv) > 2 else None
head = re.compile(r"prof window ([\d.]+) s.*actor ([\d.]+), component ([\d.]+), event ([\d.]+), blueprint ([\d.]+)")
row = re.compile(r"prof\s+\d+ (\S+)\s+(.+?)\s+calls/s\s+([\d.]+) self ms/s\s+([\d.]+) incl ms/s\s+([\d.]+) avg us\s+([\d.]+)")
labels, wins = [], defaultdict(list)
cur = None
for line in open(path, errors="replace"):
    m = re.match(r"== (\S+) window", line)
    if m:
        cur = m.group(1)
        if cur not in labels:
            labels.append(cur)
        wins[cur].append({"totals": None, "rows": {}})
        continue
    if cur is None:
        continue
    h = head.search(line)
    if h:
        wins[cur][-1]["totals"] = tuple(float(x) for x in h.groups()[1:])
        continue
    r = row.search(line)
    if r:
        kind, name = r.group(1), r.group(2)
        wins[cur][-1]["rows"][(kind, name)] = tuple(float(x) for x in r.groups()[2:])

def mean(label, key, idx):
    vals = [w["rows"][key][idx] for w in wins[label] if key in w["rows"]]
    return sum(vals) / len(wins[label]) if vals else 0.0

print("label     windows  actor  comp  blueprint  total ms/s  controller calls/s per player (frame rate)")
for l in labels:
    n = len(wins[l])
    t = [sum(w["totals"][i] for w in wins[l]) / n for i in (0, 1, 3)]
    calls = mean(l, ("ActorTick", "BP_PlayerController_C"), 0)
    players = int(re.sub(r"\D", "", l) or 1)
    print(f"{l:9} {n:7} {t[0]:6.1f} {t[1]:6.1f} {t[2]:9.1f} {sum(t):10.1f}  {calls / players:6.1f}")

first, last = labels[0], labels[-1]
keys = set()
for l in labels:
    for w in wins[l]:
        keys.update(w["rows"])
growth = []
for k in keys:
    series = [mean(l, k, 2) for l in labels]
    if max(series) < 0.2:
        continue
    growth.append((series[-1] - series[0], k, series))
growth.sort(reverse=True)
print("\nTop 15 by growth of self ms/s from", first, "to", last)
print("  ".join(f"{l:>8}" for l in labels), " kind / name")
for g, k, s in growth[:15]:
    print("  ".join(f"{v:8.2f}" for v in s), " ", k[0], k[1])

print("\nCall rates of functions with a timer or tick name")
for k in sorted(keys, key=lambda k: -mean(last, k, 0)):
    if re.search(r"Timer|Healthbar|Get_|Update|Tick", k[1]) and k[0] == "BPFunction":
        rates = [mean(l, k, 0) for l in labels]
        if max(rates) >= 50:
            print("  ".join(f"{v:8.1f}" for v in rates), " ", k[1])
