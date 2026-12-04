"""Runs every cheap breakage check after a game or UE4SS update and writes one report.

Usage: python3 -I tools/after_update.py [--record]   (SNMAS_GAME_DIR, and REPAK unless repak is on PATH)
Report: ~/.cache/snmas-mods/results/after-update-<date>.md
Exit 1 when a check fails, 2 when the game folder is missing. It never writes inside the repo.
--record is the one exception: it rewrites tools/game-baseline.json from the installed game. Run it once the
mods work again.
"""
import datetime
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
HOME = os.path.expanduser("~")
CACHE = os.path.join(HOME, ".cache/snmas-mods")
GAME = os.environ.get("SNMAS_GAME_DIR", "")
BASELINE = os.path.join(REPO, "tools/game-baseline.json")
EXE = os.path.join(GAME, "SNM2020/Binaries/Win64/SNMAS-Win64-Shipping.exe")
UE4SS_DIR = os.path.join(GAME, "SNM2020/Binaries/Win64/ue4ss")
UE4SS_DLL = os.path.join(UE4SS_DIR, "UE4SS.dll")
UE4SS_LOG = os.path.join(UE4SS_DIR, "UE4SS.log")
MANIFEST = os.path.join(GAME, "../../appmanifest_810040.acf")
TMP = os.path.join(CACHE, "tmp-after-update")

ENV = dict(os.environ, PYTHONDONTWRITEBYTECODE="1", TMPDIR=TMP)
if not shutil.which(os.environ.get("REPAK", "repak")):
    cached = os.path.join(HOME, ".cache/repak/repak_cli-x86_64-unknown-linux-gnu/repak")
    if os.path.exists(cached):
        ENV["REPAK"] = cached

failures = []  # (kind, where, detail, file, suggestion)
notes = []     # (kind, where, detail, file, suggestion), things to update that do not break the mods
steps = []     # (name, status, seconds)
tails = {}


def run(name, cmd, env=None, timeout=900):
    t0 = datetime.datetime.now()
    try:
        p = subprocess.run(cmd, cwd=REPO, env=env or ENV, capture_output=True, text=True, timeout=timeout)
        rc, out = p.returncode, p.stdout + p.stderr
    except (OSError, subprocess.TimeoutExpired) as e:
        rc, out = 99, f"{e}"
    secs = (datetime.datetime.now() - t0).total_seconds()
    return rc, out, secs


def finish(name, rc, secs, out):
    steps.append((name, "ok" if rc == 0 else "FAIL", secs))
    if rc != 0:
        tails[name] = "\n".join(out.strip().splitlines()[-25:])


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def current_install():
    info = {"exe_sha256": sha256(EXE), "exe_size": os.path.getsize(EXE)}
    try:
        info["build_id"] = re.search(r'"buildid"\s+"(\d+)"', open(MANIFEST).read()).group(1)
    except (OSError, AttributeError):
        info["build_id"] = None
    info["ue4ss_dll_sha256"] = sha256(UE4SS_DLL)
    info["ue4ss_version"] = None
    try:
        for line in open(UE4SS_LOG, encoding="utf-8", errors="replace"):
            m = re.search(r"UE4SS - (v\S+) - Git SHA #(\w+)", line)
            if m:
                info["ue4ss_version"] = f"{m.group(1)} {m.group(2)}"
                break
    except OSError:
        pass
    return info


def baseline_check(now):
    try:
        base = json.load(open(BASELINE))
    except (OSError, ValueError):
        notes.append(("no baseline", BASELINE, "tools/game-baseline.json is missing or unreadable", "tools/game-baseline.json", "run with --record once the mods work"))
        return None
    rows = []
    for key, label in (("build_id", "Steam build id"), ("exe_sha256", "game exe sha256"),
                       ("ue4ss_dll_sha256", "UE4SS.dll sha256"), ("ue4ss_version", "UE4SS version (from last log)")):
        if now.get(key) != base.get(key):
            rows.append((label, base.get(key), now.get(key)))
    return base, rows


def verify_names():
    rc, out, secs = run("verify", [sys.executable, "-I", "tools/verify_names.py"])
    finish("verify (names.lua against the pak and exe)", rc, secs, out)
    section = None
    parsed = 0
    kind_of = {"asset": "Renamed or missing Blueprint name", "class": "Renamed or missing Blueprint name",
               "widget": "Renamed or missing Blueprint name", "function": "Renamed or missing Blueprint name",
               "export": "Renamed or missing Blueprint name", "property": "Missing property",
               "engine": "Missing engine name", "cvar": "Missing cvar", "tag": "Missing gameplay tag",
               "bytecode": "Bytecode patch offset moved", "text": "Missing designer text"}
    for line in out.splitlines():
        if line.startswith("== "):
            section = line[3:].strip()
            continue
        m = re.match(r"  (MISS|RENAMED) (.+?): (.*)$", line)
        if not m:
            continue
        parsed += 1
        status, label, detail = m.groups()
        km = re.search(r"\((\w+)\)$", label)
        if label.startswith("config."):
            kind, fix = "Missing name in config.lua", section.replace("names.lua", "config.lua")
        else:
            kind, fix = kind_of.get(km.group(1) if km else "", "Unknown name kind"), section
        sug = ""
        sm = re.search(r"(close|same base|same file elsewhere|nearest): (.*)$", detail)
        if sm and sm.group(2) != "[]":
            sug = sm.group(2)
        rm = re.search(r"is now '([^']+)'", detail)
        if rm:
            sug = rm.group(1)
        row = (kind, label, detail, fix, sug)
        if status == "RENAMED":
            notes.append(("Renamed property (mod finds it at run time)",) + row[1:])
        else:
            failures.append(row)
    if rc != 0 and not parsed:
        failures.append(("verify did not finish", "tools/verify_names.py", tails.get("verify (names.lua against the pak and exe)", ""), "tools/verify_names.py or tools/uasset.py", ""))


def ue4ss_exports():
    data = open(UE4SS_DLL, "rb").read()
    files = [os.path.join("native/SNMAS_Native/src", f) for f in sorted(os.listdir(os.path.join(REPO, "native/SNMAS_Native/src"))) if f.endswith(".c")]
    files += [os.path.join("native/SNMAS_Native/zig", f) for f in sorted(os.listdir(os.path.join(REPO, "native/SNMAS_Native/zig"))) if f.endswith(".zig")]
    missing = 0
    total = 0
    seen = set()
    for rel in files:
        for sym in re.findall(r'"(\?[^"\s]+)"', open(os.path.join(REPO, rel)).read()):
            if (rel.split("/")[2], sym) in seen:
                continue
            seen.add((rel.split("/")[2], sym))
            total += 1
            if sym.encode() not in data:
                missing += 1
                base = re.match(r"\?+(\w+)@", sym)
                like = set()
                if base:
                    pat = rb"\?+" + re.escape(base.group(1).encode()) + rb"@[^\x00]{0,140}"
                    like = {m.decode("latin1") for m in re.findall(pat, data)}
                close = ", ".join(sorted(like)[:3])
                failures.append(("UE4SS export missing", sym, "native code looks this symbol up with GetProcAddress", rel, close))
    steps.append((f"UE4SS exports used by native code ({total} symbols)", "ok" if not missing else "FAIL", 0))


def native_scan(base, now):
    exe_same = base and base.get("exe_sha256") == now["exe_sha256"]
    rva = base.get("thunk_rva") if exe_same else None  # optional, the partial scan needs none
    out_dir = os.path.join(CACHE, "aut")
    os.makedirs(out_dir, exist_ok=True)
    binary = os.path.join(out_dir, "scan_test")
    rc, out, secs = run("scan build", ["gcc", "-O2", "-o", binary, "tools/scan_test.c"])
    if rc != 0:
        finish("native AOB scan (build of tools/scan_test.c)", rc, secs, out)
        failures.append(("Test fail", "tools/scan_test.c does not compile", out[-300:], "native/SNMAS_Native/src/scan.h", ""))
        return rva
    cmd = [binary, EXE] + ([rva] if rva else [])
    rc, out, secs = run("scan", cmd)
    mode = "full, thunk RVA " + rva if rva else "partial, finds GFrameCounter itself"
    finish(f"native AOB scan, scan.h against the exe ({mode})", rc, secs, out)
    if rc != 0:
        found = ", ".join(l.split()[0] for l in out.splitlines() if "rva 0x0" not in l and "rva" in l)
        failures.append(("AOB pattern miss", "Scan_FrameCounter or Scan_ThreadTimes", f"scan_test exit {rc}. Found before failing: {found or 'nothing'}",
                         "native/SNMAS_Native/src/scan.h (and zig/scan.zig)", "see docs/porting.md, AOB pattern refresh"))
    elif not exe_same:
        notes.append(("AOB scan was partial", "thunk RVA", "the exe differs from the baseline, so the recorded GetFrameCount thunk RVA does not apply",
                      "tools/game-baseline.json", "the partial scan is enough, run just record-baseline"))
    return rva


def native_checks(rva):
    env = dict(ENV, SNMAS_EXE=EXE)
    if rva:
        env["SNMAS_THUNK_RVA"] = rva
    rc, out, secs = run("native-test", ["just", "native-test"], env)
    finish("native-test (zig tests, exe scan when the RVA is known)", rc, secs, out)
    if rc != 0:
        failures.append(("Test fail", "just native-test", "\n".join(out.strip().splitlines()[-6:]), "native/SNMAS_Native/zig/*.zig", ""))
    rc, out, secs = run("native-verify", ["just", "native-verify"])
    finish("native-verify (two path reproducible build)", rc, secs, out)
    if rc != 0:
        failures.append(("Native build broken", "just native-verify", "\n".join(out.strip().splitlines()[-6:]), "native/build.sh or native/SNMAS_Native/src/*.c", ""))


def lint_and_test():
    rc, out, secs = run("lint", ["just", "lint"])
    finish("lint", rc, secs, out)
    if rc != 0:
        failures.append(("Test fail", "just lint", "\n".join(out.strip().splitlines()[-6:]), "the file named in the lint output", ""))
    rc, out, secs = run("test", ["just", "test"])
    finish("test (mock harness)", rc, secs, out)
    if rc != 0:
        bad = [l for l in out.splitlines() if l.startswith("FAIL") or "error:" in l or "stack traceback" in l]
        for l in bad[:15] or out.strip().splitlines()[-3:]:
            failures.append(("Test fail", l.strip()[:160], "from tests/run.sh, the pattern is in that file", "tests/run.sh and the mod's Scripts/main.lua or names.lua", ""))


def log_notes():
    try:
        lines = open(UE4SS_LOG, encoding="utf-8", errors="replace").read().splitlines()
    except OSError:
        return
    seen = set()
    for l in lines:
        text = l[l.find("]") + 2:][:150]
        if text in seen:
            continue
        seen.add(text)
        if re.search(r"\[PS\] Failed to find|\[SNMAS_Native\].*(off:|not loading|not found|panic)|\[SNMAS_[A-Za-z]+\].*(class not found|hook failed)", l, re.I):
            notes.append(("Line in the last UE4SS.log", text, "from the last game run, which may predate the update", UE4SS_LOG, ""))


def table(rows, head):
    out = ["| " + " | ".join(head) + " |", "|" + "---|" * len(head)]
    for r in rows:
        out.append("| " + " | ".join(str(c).replace("|", "\\|").replace("\n", " ") if c else "-" for c in r) + " |")
    return out


def write_report(now, drift):
    date = datetime.date.today().isoformat()
    path = os.path.join(CACHE, "results", f"after-update-{date}.md")
    os.makedirs(os.path.dirname(path), exist_ok=True)
    L = [f"# After update report {date}", "", f"- Result: {'FAIL, ' + str(len(failures)) + ' finding(s)' if failures else 'ok'}",
         f"- Game folder: {GAME}", f"- Next step: docs/porting.md", ""]
    L += ["## Install", ""]
    L += [f"- Steam build id: {now['build_id']}", f"- Game exe: {now['exe_size']} bytes, sha256 {now['exe_sha256'][:16]}",
          f"- UE4SS: {now['ue4ss_version']}, UE4SS.dll sha256 {now['ue4ss_dll_sha256'][:16]}"]
    if drift is None:
        L.append("- Baseline: missing")
    elif drift[1]:
        L.append("- Changed since the recorded baseline (tools/game-baseline.json):")
        L += ["  - " + f"{a}: {b} to {c}" for a, b, c in drift[1]]
    else:
        L.append("- Same as the recorded baseline")
    L += ["", "## Checks", ""] + table([(n, s, f"{t:.0f}s") for n, s, t in steps], ["check", "result", "time"]) + [""]
    L += ["## Failures", ""]
    if not failures:
        L += ["None.", ""]
    for kind in dict.fromkeys(f[0] for f in failures):
        L += [f"### {kind}", ""]
        L += table([(f[1], f[3], f[4], f[2]) for f in failures if f[0] == kind], ["name", "file to fix", "suggested close match", "detail"]) + [""]
    if notes:
        L += ["## Not breaking, but update", ""]
        L += table([(n[0], n[1], n[3], n[4], n[2]) for n in notes], ["kind", "name", "file", "suggestion", "detail"]) + [""]
    for name, tail in tails.items():
        L += [f"## Output tail: {name}", "", "```", tail, "```", ""]
    open(path, "w").write("\n".join(L))
    return path


def main():
    if not GAME or not os.path.exists(EXE):
        sys.exit("set SNMAS_GAME_DIR to the game folder that holds SNM2020/")
    os.makedirs(TMP, exist_ok=True)
    now = current_install()
    if "--record" in sys.argv:
        try:
            old = json.load(open(BASELINE))
        except (OSError, ValueError):
            old = {}
        old.update(now)
        old.pop("thunk_rva", None)
        json.dump(old, open(BASELINE, "w"), indent=2)
        open(BASELINE, "a").write("\n")
        print(f"recorded {BASELINE}. Add thunk_rva by hand to make the scan use the GetFrameCount thunk.")
        return 0
    drift = baseline_check(now)
    verify_names()
    ue4ss_exports()
    rva = native_scan(drift[0] if drift else None, now)
    native_checks(rva)
    lint_and_test()
    log_notes()
    path = write_report(now, drift)
    print(f"after-update: {len(failures)} finding(s), {len(notes)} note(s). Report: {path}")
    for kind in dict.fromkeys(f[0] for f in failures):
        print(f"  {kind}: {sum(1 for f in failures if f[0] == kind)}")
    return 1 if failures else 0


sys.exit(main())
