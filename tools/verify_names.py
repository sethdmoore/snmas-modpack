"""Checks every game name the mods depend on against an installed copy of the game.

Reads each mod's names.lua (through tools/manifest_json.lua), opens the game's pak with repak, and checks
assets in the pak listing, exports and names in each asset's header, engine and cvar names in the game exe,
gameplay tags in DefaultGameplayTags.ini, and the original bytes at bytecode patch offsets. Prints close
matches for every miss and exits 1 if anything is missing.

Usage: python3 -I tools/verify_names.py   (SNMAS_GAME_DIR, and REPAK unless repak is on PATH)
"""
import difflib
import glob
import json
import os
import re
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import uasset  # noqa: E402

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
GAME = os.environ.get("SNMAS_GAME_DIR")
REPAK = os.environ.get("REPAK", "repak")
LUA = os.environ.get("LUA", "lua5.4")
if not GAME:
    sys.exit("set SNMAS_GAME_DIR to the game folder, the one that holds SNM2020/")
PAK = os.path.join(GAME, "SNM2020/Content/Paks/SNM2020-WindowsNoEditor.pak")
EXE = os.path.join(GAME, "SNM2020/Binaries/Win64/SNMAS-Win64-Shipping.exe")


def run(*args):
    return subprocess.run(args, check=True, capture_output=True).stdout


listing = set(run(REPAK, "list", PAK).decode().split())
basenames = {}
for path in listing:
    basenames.setdefault(os.path.basename(path), []).append(path)
exe = open(EXE, "rb").read()
packages, files = {}, {}


def pak_path(package):
    if package.startswith("/Game/"):
        return "SNM2020/Content/" + package[len("/Game/"):]
    if package.startswith("/Engine/"):
        return "Engine/Content/" + package[len("/Engine/"):]
    return None


def pak_file(path):
    if path not in files:
        files[path] = run(REPAK, "get", PAK, path) if path in listing else None
    return files[path]


def package(name):
    if name not in packages:
        base = pak_path(name)
        data = base and pak_file(base + ".uasset")
        packages[name] = uasset.Package(data) if data else None
    return packages[name]


def in_exe(s):
    return s.encode() in exe or s.encode("utf-16-le") in exe


def close(word, pool, n=5):
    return difflib.get_close_matches(word, sorted(pool), n=n, cutoff=0.6)


def strip_number(s):
    return re.sub(r"_\d+$", "", s)


def object_of(entry):
    if entry.get("object"):
        return entry["object"]
    return re.split(r"[.:]", entry["name"])[-1]


def check_asset(name):
    base = pak_path(name)
    if base and (base + ".uasset" in listing or base + ".umap" in listing):
        return None
    leaf = name.rsplit("/", 1)[-1] + ".uasset"
    moved = basenames.get(leaf, [])
    hint = f"same file elsewhere: {moved}" if moved else f"close: {close(leaf, basenames)}"
    return f"asset not in pak. {hint}"


def check_export(entry):
    asset = entry["asset"]
    miss = check_asset(asset)
    if miss:
        return miss
    pkg = package(asset)
    obj = object_of(entry)
    exports = pkg.export_names()
    if obj in exports:
        return None
    same = sorted(e for e in exports if strip_number(e) == strip_number(obj))
    hint = f"same base: {same}" if same else f"close: {close(obj, exports)}"
    return f"'{obj}' not exported by {asset}. {hint}"


FIELD_SHAPE = re.compile(r"^(.+)_(\d+)_([0-9A-F]{32})$")


def renamed_field(obj, names):
    """Blueprint struct fields are <DisplayName>_<counter>_<GUID>. A rename keeps the GUID, a delete and recreate
    changes the counter and the GUID but keeps the display name. Returns the name the field has now, or None."""
    m = FIELD_SHAPE.match(obj)
    if not m:
        return None
    for n in sorted(names):
        f = FIELD_SHAPE.match(n)
        if f and f.group(3) == m.group(3):
            return n
    for n in sorted(names):
        f = FIELD_SHAPE.match(n)
        if f and f.group(1) == m.group(1):
            return n
    return None


def check_property(entry):
    asset = entry["asset"]
    miss = check_asset(asset)
    if miss:
        return miss
    names = package(asset).names
    obj = object_of(entry)
    if entry.get("prefix"):
        if any(n.startswith(obj) for n in names):
            return None
        return f"no name starting with '{obj}' in {asset}. close: {close(obj, {n[:len(obj) + 4] for n in names})}"
    if obj in names:
        return None
    renamed = renamed_field(obj, names)
    if renamed:
        return f"RENAMED '{obj}' is now '{renamed}' in {asset}. The mod finds it at run time, update names.lua"
    return f"'{obj}' not in the name map of {asset}. close: {close(obj, names)}"


def check_engine(entry):
    obj = object_of(entry).replace("Default__", "")
    return None if in_exe(obj) else f"'{obj}' not found in the game exe"


def check_cvar(name):
    return None if in_exe(name) else f"cvar '{name}' not found in the game exe"


def tags():
    ini = pak_file("SNM2020/Config/DefaultGameplayTags.ini") or b""
    return set(re.findall(r'Tag="([^"]+)"', ini.decode("utf-8", "replace")))


def check_tag(name):
    known = tags()
    return None if name in known else f"tag '{name}' not in DefaultGameplayTags.ini. close: {close(name, known)}"


def check_bytecode(entry):
    asset = entry["asset"]
    miss = check_asset(asset)
    if miss:
        return miss
    data = pak_file(pak_path(asset) + ".uexp")
    if data is None:
        return f"{asset}.uexp not in pak"
    want = bytes.fromhex(entry["bytes"])
    off = int(entry["offset"])
    if data[off:off + len(want)] == want:
        return None
    found = [m.start() for m in re.finditer(re.escape(want), data)]
    found.sort(key=lambda x: abs(x - off))
    return (f"bytes at {off} are {data[off:off + len(want)].hex()}, expected {want.hex()}. "
            f"{len(found)} matches in the file, nearest: {found[:5]}")


def check_text(entry):
    """Designer text stored in an asset's .uexp, as UTF-8 or UTF-16."""
    asset = entry["asset"]
    miss = check_asset(asset)
    if miss:
        return miss
    data = pak_file(pak_path(asset) + ".uexp")
    if data is None:
        return f"{asset}.uexp not in pak"
    name = entry["name"]
    if name.encode() in data or name.encode("utf-16-le") in data:
        return None
    return f"text '{name}' not found in {asset}.uexp"


def check_config_class(name):
    if in_exe(name):
        return None
    if name.endswith("_C"):
        for path in basenames.get(name[:-2] + ".uasset", []):
            pkg = package("/Game/" + path[len("SNM2020/Content/"):-len(".uasset")])
            if pkg and name in pkg.export_names():
                return None
    return f"class '{name}' is neither in the exe nor exported by an asset named {name[:-2]}"


KINDS = {
    "asset": lambda e: check_asset(e["name"]),
    "class": check_export,
    "widget": check_export,
    "function": check_export,
    "export": check_export,
    "property": check_property,
    "engine": check_engine,
    "cvar": lambda e: check_cvar(e["name"]),
    "tag": lambda e: check_tag(e["name"]),
    "bytecode": check_bytecode,
    "text": check_text,
}


def config_checks(spec, value):
    """Yields (label, error) for a config field that holds game names, as described in names.lua _config."""
    if value is None:
        return
    if spec == "classkeys":
        for k in sorted(value):
            yield k, check_config_class(k)
    elif spec == "cvars":
        for item in value:
            name = item[0] if isinstance(item, list) else item
            if not name.startswith("mod:"):
                yield name, check_cvar(name)
    elif spec == "cvarpresets":
        for preset in sorted(value):
            for name, err in config_checks("cvars", value[preset]):
                yield name, err
    elif spec == "tag":
        yield value, check_tag(value)
    elif spec == "classpath":
        asset, obj = value.split(".", 1)
        yield value, check_export({"asset": asset, "name": value, "object": obj})
    elif spec.startswith("widgetkeys:"):
        asset = spec.split(":", 1)[1]
        for k in sorted(value):
            yield k, check_export({"asset": asset, "name": k})
    else:
        yield spec, f"unknown _config kind '{spec}' in names.lua"


manifests = sorted(glob.glob(os.path.join(REPO, "mods/shared/*/names.lua")) +
                   glob.glob(os.path.join(REPO, "mods/*/Scripts/names.lua")))
total = missing = 0
for manifest in manifests:
    mod_dir = os.path.dirname(manifest)
    config = os.path.join(mod_dir, "config.lua")
    data = json.loads(run(LUA, os.path.join(REPO, "tools/manifest_json.lua"), manifest, config))
    rel = os.path.relpath(manifest, REPO)
    print(f"== {rel}")
    results = []
    for key, entry in sorted(data["names"].items()):
        if key == "_config":
            continue
        check = KINDS.get(entry.get("kind"))
        error = check(entry) if check else f"unknown kind '{entry.get('kind')}'"
        results.append((f"{key} ({entry.get('kind')})", error))
    for field, spec in sorted(data["names"].get("_config", {}).items()):
        for label, error in config_checks(spec, data["config"].get(field)):
            results.append((f"config.{field}: {label}", error))
    for label, error in results:
        total += 1
        if error and error.startswith("RENAMED"):
            print(f"  RENAMED {label}: {error[len('RENAMED '):]}")
        elif error:
            missing += 1
            print(f"  MISS {label}: {error}")
    print(f"  {sum(1 for _, e in results if not e or e.startswith('RENAMED'))} of {len(results)} found")

print(f"{total - missing} of {total} names found, {missing} missing")
sys.exit(1 if missing else 0)
