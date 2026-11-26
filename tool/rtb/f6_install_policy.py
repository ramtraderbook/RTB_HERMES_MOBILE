#!/usr/bin/env python3
"""F6 production batch: install the rtb_orchestration_policy plugin.

Plan mode (default) prints the actions and writes nothing.
  --apply <backup_dir>     install (requires an existing section-19 backup dir)
  --rollback <backup_dir>  restore saved configs and remove the plugin dir

Config edits are minimal text edits that keep each file's line endings;
every edited file is re-parsed with PyYAML and must differ only in
plugins.enabled (+ kanban.max_in_progress_per_profile on the default
profile). Never prints config contents.
"""
import argparse
import json
import os
import shutil
import subprocess
import sys
from pathlib import Path

PLUGIN = "rtb_orchestration_policy"
REPO = Path(__file__).resolve().parents[2]
SRC = REPO / "bridge" / PLUGIN
MAP = {
    "default": (["*"], 4),
    "rtb-orquestador": (["rtb-worker", "rtb-revisor", "rtbanalysis"], 3),
    "rtb-worker": ([], 2),
    "rtb-revisor": ([], 2),
    "rtbanalysis": ([], 2),
    "rtbtrading": ([], 1),
}
GLOBAL_MAX, PER_PROFILE_KANBAN = 8, 4


def profile_home(hermes_root, name):
    return Path(hermes_root) if name == "default" else Path(hermes_root) / "profiles" / name


def venv_home_key(hermes_root):
    py = Path(hermes_root) / "hermes-agent" / "venv" / "Scripts" / "python.exe"

    def key(home):
        out = subprocess.run(
            [str(py), "-c", "import sys,hermes_constants as h;print(h.hermes_home_key(sys.argv[1]))", str(home)],
            cwd=str(Path(hermes_root) / "hermes-agent"), capture_output=True, text=True, check=True)
        return out.stdout.strip()
    return key


def discover_profiles(hermes_root):
    """Every profile home that has a config: default plus profiles/<name>."""
    names = ["default"] if (Path(hermes_root) / "config.yaml").exists() else []
    pdir = Path(hermes_root) / "profiles"
    if pdir.is_dir():
        names += sorted(d.name for d in pdir.iterdir() if (d / "config.yaml").is_file())
    return names


def build_policy(hermes_root, home_key, existing=None, profiles=None):
    """Merge: an existing policy is kept as the owner left it; only profiles
    missing from it are added (known ones from MAP, any other one default-deny:
    it may delegate to nobody, and Hermes General's '*' covers it)."""
    raw = existing or {"profiles": {}, "global_max_active": GLOBAL_MAX}
    raw.setdefault("profiles", {})
    for name in profiles if profiles is not None else list(MAP):
        if name in raw["profiles"]:
            continue
        k = home_key(profile_home(hermes_root, name))
        if not k:
            raise SystemExit(f"empty home key for {name}")
        to, cap = MAP.get(name, ([], None))
        raw["profiles"][name] = {"home_key": k, "delegates_to": to, "max_active": cap}
    sys.path.insert(0, str(SRC.parent))
    from rtb_orchestration_policy.config import load  # validates, fail closed
    load(raw)
    return raw


def _nl(text):
    return "\r\n" if "\r\n" in text else "\n"


def _block_end(lines, start):
    """Index after the indented block that starts below lines[start]."""
    j = start + 1
    while j < len(lines) and (lines[j].startswith(" ") or lines[j].strip() == "" or lines[j].lstrip().startswith("#")):
        j += 1
    return j


def edit_config(text, default_profile):
    """Return text with PLUGIN in plugins.enabled (and the kanban cap on default).

    Minimal text edit that keeps comments, order and line endings. Accepts
    `enabled:` anywhere in the plugins block, as a block list, `[]` or a flow
    list. Anything else is refused rather than guessed.
    """
    nl = _nl(text)
    lines = text.split(nl)
    try:
        pi = lines.index("plugins:")
    except ValueError:
        raise SystemExit("no top-level plugins: block")
    end = _block_end(lines, pi)
    ei = next((k for k in range(pi + 1, end) if lines[k].startswith("  enabled:")), None)
    if ei is None:
        raise SystemExit("plugins.enabled not found")
    value = lines[ei].split(":", 1)[1].strip()
    if value == "":
        j = ei + 1
        items = []
        while j < len(lines) and lines[j].startswith("    - "):
            items.append(lines[j][6:].strip())
            j += 1
        if PLUGIN not in items:
            lines.insert(j, f"    - {PLUGIN}")
    elif value.startswith("[") and value.endswith("]"):
        items = [x.strip() for x in value[1:-1].split(",") if x.strip()]
        if PLUGIN not in items:
            items.append(PLUGIN)
        lines[ei] = "  enabled: [" + ", ".join(items) + "]"
    else:
        raise SystemExit("unsupported plugins.enabled form")
    if default_profile:
        if "kanban:" not in lines:
            raise SystemExit("default profile has no kanban: block")
        ki = lines.index("kanban:")
        kend = _block_end(lines, ki)
        mi = next((k for k in range(ki + 1, kend) if lines[k].startswith("  max_in_progress_per_profile:")), None)
        wanted = f"  max_in_progress_per_profile: {PER_PROFILE_KANBAN}"
        if mi is None:
            lines.insert(ki + 1, wanted)
        else:
            lines[mi] = wanted
    return nl.join(lines)


def check_edit(before, after, default_profile, yaml_mod):
    a, b = yaml_mod.safe_load(before) or {}, yaml_mod.safe_load(after) or {}
    en = b["plugins"]["enabled"]
    assert PLUGIN in en and [x for x in en if x != PLUGIN] == [x for x in (a["plugins"]["enabled"] or []) if x != PLUGIN]
    a["plugins"]["enabled"] = en
    if default_profile:
        assert b["kanban"]["max_in_progress_per_profile"] == PER_PROFILE_KANBAN
        a["kanban"]["max_in_progress_per_profile"] = PER_PROFILE_KANBAN
    assert a == b, "config differs beyond the intended keys"


def atomic_write(path, data: bytes):
    tmp = Path(str(path) + ".f6tmp")
    tmp.write_bytes(data)
    os.replace(tmp, path)


def owner_only(path, acl):
    if acl:
        acl(path)


def win_owner_only(path):
    user = os.environ.get("USERNAME", "Administrator")
    subprocess.run(["icacls", str(path), "/inheritance:r", "/grant:r", f"{user}:F", "SYSTEM:F"],
                   check=True, capture_output=True)


def install_plugin(plug):
    """Swap the plugin directory in by rename; restore the old copy on failure."""
    plug = Path(plug)
    plug.parent.mkdir(parents=True, exist_ok=True)
    new, old = Path(str(plug) + ".new"), Path(str(plug) + ".old")
    for d in (new, old):
        if d.exists():
            shutil.rmtree(d)
    shutil.copytree(SRC, new, ignore=shutil.ignore_patterns("tests", "__pycache__", "*.pyc"))
    if plug.exists():
        os.replace(plug, old)
    try:
        os.replace(new, plug)
    except OSError:
        if old.exists():
            os.replace(old, plug)
        raise
    if old.exists():
        shutil.rmtree(old, ignore_errors=True)


def win_acl_is_private(path):
    out = subprocess.run(["icacls", str(path)], capture_output=True, text=True).stdout
    return not any(w in out for w in ("Everyone", "BUILTIN\\Users", "Authenticated Users"))


def validate_backup(backup_dir, acl_check=None):
    """A section-19 backup made by hermes_backup.py (META.json present) whose
    ACL does not grant broad access; checked before the first mutation."""
    backup_dir = Path(backup_dir)
    if not backup_dir.is_dir() or not (backup_dir / "META.json").is_file():
        raise SystemExit("backup dir is not a hermes_backup.py backup (META.json missing)")
    if acl_check is not None and not acl_check(backup_dir):
        raise SystemExit("backup dir grants broad access; refusing")
    return backup_dir


def apply(hermes_root, engram_dir, backup_dir, home_key, yaml_mod, acl=None, log=print,
          acl_check=None, profiles=None):
    """Install or sync the policy for every profile (idempotent; run after a
    profile is created). All config edits are computed and checked before any
    file is written."""
    backup_dir = validate_backup(backup_dir, acl_check)
    profiles = profiles if profiles is not None else discover_profiles(hermes_root)
    pj = Path(engram_dir) / "orchestration.json"
    existing = json.loads(pj.read_text(encoding="utf-8")) if pj.exists() else None
    policy = build_policy(hermes_root, home_key, existing, profiles)
    edits = {}
    for name in profiles:
        cfg = profile_home(hermes_root, name) / "config.yaml"
        raw = cfg.read_bytes()
        text = raw.decode("utf-8")
        out = edit_config(text, name == "default")
        if out != text:
            check_edit(text, out, name == "default", yaml_mod)
        edits[name] = (cfg, raw, text, out)
    # Writes start only after every profile validated.
    if pj.exists():
        before = backup_dir / "orchestration.json.before"
        if not before.exists():
            before.write_bytes(pj.read_bytes())
    saved = backup_dir / "f6-configs"
    saved.mkdir(exist_ok=True)
    for name, (cfg, raw, text, out) in edits.items():
        keep = saved / f"{name}.yaml"
        if not keep.exists():  # first apply keeps the true original
            keep.write_bytes(raw)
    for name in profiles:
        install_plugin(profile_home(hermes_root, name) / "plugins" / PLUGIN)
        log(f"plugin installed: {name}")
    Path(engram_dir).mkdir(parents=True, exist_ok=True)
    atomic_write(pj, json.dumps(policy, indent=2).encode("utf-8"))
    owner_only(pj, acl)
    log(f"policy written: {pj} ({len(policy['profiles'])} profiles)")
    for name, (cfg, raw, text, out) in edits.items():
        if out != text:
            atomic_write(cfg, out.encode("utf-8"))
            log(f"config updated: {name}")
        else:
            log(f"config unchanged: {name}")


def unedit_config(current, original, default_profile):
    """Reverse only the F6 keys in the CURRENT text (later edits are kept):
    drop the plugin from plugins.enabled and give kanban's per-profile cap
    back its original line (or remove it if the original had none)."""
    nl = _nl(current)
    lines = current.split(nl)
    lines = [l for l in lines if l.strip() != f"- {PLUGIN}"]
    for i, l in enumerate(lines):
        if l.startswith("  enabled: [") and l.rstrip().endswith("]"):
            items = [x.strip() for x in l.split("[", 1)[1].rsplit("]", 1)[0].split(",") if x.strip()]
            if PLUGIN in items:
                lines[i] = "  enabled: [" + ", ".join(x for x in items if x != PLUGIN) + "]"
    if default_profile:
        orig = [l for l in original.split(_nl(original)) if l.startswith("  max_in_progress_per_profile:")]
        idx = [i for i, l in enumerate(lines) if l.startswith("  max_in_progress_per_profile:")]
        if idx:
            if orig:
                lines[idx[0]] = orig[0]
            else:
                del lines[idx[0]]
    return nl.join(lines)


def rollback(hermes_root, backup_dir, log=print):
    saved = Path(backup_dir) / "f6-configs"
    if not saved.is_dir():
        raise SystemExit("no f6-configs in backup")
    pre = Path(backup_dir) / "f6-prerollback"
    pre.mkdir(exist_ok=True)
    names = [k.stem for k in sorted(saved.glob("*.yaml"))]
    for name in names:
        cfg = profile_home(hermes_root, name) / "config.yaml"
        if not cfg.exists():
            continue
        current = cfg.read_bytes()
        (pre / f"{name}.yaml").write_bytes(current)
        text = current.decode("utf-8")
        out = unedit_config(text, (saved / f"{name}.yaml").read_bytes().decode("utf-8"), name == "default")
        if out != text:
            atomic_write(cfg, out.encode("utf-8"))
            log(f"config reverted: {name}")
    for name in names:
        plug = profile_home(hermes_root, name) / "plugins" / PLUGIN
        if plug.exists():
            shutil.rmtree(plug)
            log(f"plugin removed: {name}")


def main(argv=None):
    ap = argparse.ArgumentParser()
    g = ap.add_mutually_exclusive_group()
    g.add_argument("--apply", metavar="BACKUP_DIR")
    g.add_argument("--rollback", metavar="BACKUP_DIR")
    a = ap.parse_args(argv)
    la = os.environ["LOCALAPPDATA"]
    hermes_root = Path(la) / "hermes"
    engram_dir = Path(la) / "rtb-engram"
    if a.rollback:
        rollback(hermes_root, a.rollback)
    elif a.apply:
        import yaml
        apply(hermes_root, engram_dir, a.apply, venv_home_key(hermes_root), yaml, acl=win_owner_only,
              acl_check=win_acl_is_private)
    else:
        names = discover_profiles(hermes_root)
        for name in names:
            print(f"plan: copy {SRC} -> {profile_home(hermes_root, name) / 'plugins' / PLUGIN}")
        print(f"plan: merge {engram_dir / 'orchestration.json'} (existing entries kept; new profiles default-deny) for {', '.join(names)}")
        print(f"plan: enable {PLUGIN} in {len(names)} profile configs; default kanban.max_in_progress_per_profile={PER_PROFILE_KANBAN}")


if __name__ == "__main__":
    main()
