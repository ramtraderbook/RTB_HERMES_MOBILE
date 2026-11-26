"""RTB F2 batch: standalone Hermes Dashboard to loopback behind Tailscale Serve HTTPS.

Owner-approved batch (docs/f2-change-batch.md). Never prints config contents or secrets.
Rolls back automatically if any verification fails.
"""
import datetime, hashlib, json, os, re, shutil, subprocess, sys, time

import yaml
from pathlib import Path

HOME = Path(os.environ["LOCALAPPDATA"]) / "hermes"
CFG = HOME / "config.yaml"
VBS = HOME / "dashboard-service" / "Hermes_Dashboard_Tailscale.vbs"
TASK = "Hermes_Dashboard_Tailscale"
PORT = 9120


def ps(cmd):
    return subprocess.run(["powershell", "-NoProfile", "-Command", cmd], capture_output=True, text=True)


def ts(*args):
    return subprocess.run(["tailscale", *args], capture_output=True, text=True)


def http_code(url):
    r = subprocess.run(["curl.exe", "-s", "-o", "NUL", "-m", "8", "-w", "%{http_code}", url], capture_output=True, text=True)
    return r.stdout.strip() or "000"


def ws_code(url):
    r = subprocess.run(["curl.exe", "-s", "-o", "NUL", "-m", "8", "-w", "%{http_code}",
                        "-H", "Connection: Upgrade", "-H", "Upgrade: websocket",
                        "-H", "Sec-WebSocket-Version: 13", "-H", "Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==", url],
                       capture_output=True, text=True)
    return r.stdout.strip() or "000"


def listeners():
    out = ps(f"Get-NetTCPConnection -State Listen -LocalPort {PORT} -ErrorAction SilentlyContinue | "
             "ForEach-Object { $_.LocalAddress + ' ' + $_.OwningProcess }").stdout
    return [l.split() for l in out.splitlines() if l.strip()]


def dashboard_pids():
    out = ps("Get-CimInstance Win32_Process | Where-Object { $_.CommandLine -match 'hermes_cli.main\\s+dashboard' "
             f"-and $_.CommandLine -match '--port(=|\\s+){PORT}(\\s|$)' }} | ForEach-Object {{ $_.ProcessId }}").stdout
    return [int(x) for x in out.split() if x.isdigit()]


def gateway_state():
    pid_file = HOME / "gateway.pid"
    raw = pid_file.read_text(encoding="utf-8").strip() if pid_file.exists() else ""
    m = re.search(r"\d+", raw)
    pid = int(m.group()) if m else None
    alive = bool(pid) and str(pid) in ps(f"Get-Process -Id {pid} -ErrorAction SilentlyContinue | % Id").stdout.split()
    platforms = {}
    try:
        state = json.loads((HOME / "gateway_state.json").read_text(encoding="utf-8"))

        def walk(node, path=""):
            if isinstance(node, dict):
                for k, v in node.items():
                    key = str(k).lower()
                    if key in ("telegram", "discord") and isinstance(v, dict):
                        flags = {f: v.get(f) for f in ("connected", "state", "status") if f in v and not isinstance(v.get(f), (dict, list))}
                        platforms[f"{path}{k}"] = flags
                    walk(v, f"{path}{k}.")
            elif isinstance(node, list):
                for i, v in enumerate(node):
                    walk(v, f"{path}{i}.")
        walk(state)
    except Exception as exc:  # never print contents
        platforms = {"error": type(exc).__name__}
    hb_age = None
    hb = HOME / "gateway_state.json"
    if hb.exists():
        hb_age = round(time.time() - hb.stat().st_mtime)
    return {"pid": pid, "alive": alive, "state_age_s": hb_age, "platforms": platforms}


TRANSIENT_TASK_STATES = ("Ready", "Running")


def parse_rtb_task_line(line):
    """PROD-01 identity: task name and enabled flag, never Ready/Running."""
    name, sep, value = line.strip().partition("=")
    if not sep or not name or value in TRANSIENT_TASK_STATES or value not in ("True", "False"):
        raise RuntimeError("RTB task comparison requires name=enabled")
    return f"{name}={value}"


def _ps_checked(cmd):
    result = ps(cmd)
    if result.returncode != 0:
        raise RuntimeError("PowerShell command failed")
    return result


def rtb_processes():
    """PROD-01 stable state: Engram process count, RTB scheduled-task existence
    and enabled flag, and whether RTB-Flow Data (127.0.0.1:8000) is listening.
    Ready/Running flips on its own and is not compared. terminal64 (RTB-MT5
    runs) starts and exits every few seconds on its own and is reported only.
    A non-zero PowerShell exit raises; empty stdout is not treated as success."""
    engram = _ps_checked("(Get-Process -Name engram -ErrorAction SilentlyContinue | Measure-Object).Count").stdout.strip()
    tasks = _ps_checked("Get-ScheduledTask | Where-Object { $_.TaskName -match 'RTB' } | Sort-Object TaskName | "
                        "ForEach-Object { $_.TaskName + '=' + $_.Settings.Enabled }").stdout.splitlines()
    data = _ps_checked("[bool](Get-NetTCPConnection -State Listen -LocalPort 8000 -ErrorAction SilentlyContinue)").stdout.strip()
    return {"engram": engram, "rtb_tasks": [parse_rtb_task_line(t) for t in tasks if t.strip()],
            "rtb_flow_data_8000": data}


def platforms_healthy(platforms):
    """True only when telegram and discord are both present with state connected.

    An error marker, a non-dict payload, or a missing platform is unhealthy.
    """
    if not isinstance(platforms, dict) or "error" in platforms:
        return False
    found = {"telegram": False, "discord": False}
    for key, flags in platforms.items():
        name = str(key).split(".")[-1].lower()
        if name not in found:
            continue
        if not isinstance(flags, dict) or flags.get("state") != "connected":
            return False
        found[name] = True
    return found["telegram"] and found["discord"]


def mt5_info():
    return ps("(Get-Process -Name terminal64 -ErrorAction SilentlyContinue | Measure-Object).Count").stdout.strip()


def atomic_write(path, data):
    tmp = path.with_name(path.name + ".rtb-tmp")
    tmp.write_bytes(data)
    os.replace(tmp, path)


def sha_bytes(b):
    return hashlib.sha256(b).hexdigest()


def sha(p):
    return hashlib.sha256(p.read_bytes()).hexdigest()


def dns_name():
    d = json.loads(ts("status", "--json").stdout)
    return d["Self"]["DNSName"].rstrip(".")


def ts_ip():
    return ts("ip", "-4").stdout.split()[0]


def wait_listen(addr, timeout=60):
    end = time.time() + timeout
    while time.time() < end:
        if any(l[0] == addr for l in listeners()):
            return True
        time.sleep(2)
    return False


KILLED = []


def _is_dashboard(cmd):
    c = cmd.lower()
    return ("hermes_cli" in c or "hermes-agent" in c) and "gateway" not in c and (
        re.search(r"dashboard", c) is not None or "runpy" in c)


def ancestors(pid, limit=8):
    chain = []
    for _ in range(limit):
        out = ps(f"(Get-CimInstance Win32_Process -Filter 'ProcessId={pid}').ParentProcessId").stdout.strip()
        if not out.isdigit() or int(out) in chain or int(out) == 0:
            break
        pid = int(out)
        chain.append(pid)
    return chain


def owner_in_dashboard_tree(pid, dash_pids, parents=None):
    """The 9120 owner is the dashboard itself or a descendant of a dashboard root."""
    chain = parents if parents is not None else ancestors(pid)
    return pid in dash_pids or any(p in dash_pids for p in chain)


def restart_dashboard():
    gw = gateway_state()["pid"]
    owners = {int(p) for _, p in listeners() if p.isdigit()}
    targets = set(dashboard_pids()) | owners
    targets.discard(gw)
    dash = set(dashboard_pids())
    for owner in owners:  # decide before killing anything (agy/JD-C-001)
        if owner == gw or not owner_in_dashboard_tree(owner, dash):
            raise RuntimeError("port 9120 is owned by a process outside the Hermes dashboard tree; nothing killed")
    # Stop the launcher task first: with MultipleInstances=IgnoreNew a still-running
    # wscript would silently drop the later Start-ScheduledTask.
    ps(f"Stop-ScheduledTask -TaskName '{TASK}' -ErrorAction SilentlyContinue")
    for pid in sorted(targets):
        cmd = ps(f"(Get-CimInstance Win32_Process -Filter 'ProcessId={pid}').CommandLine").stdout
        if not cmd.strip():
            continue  # already exited with its parent's tree
        if pid not in owners and not _is_dashboard(cmd):
            print("SKIP-KILL non-dashboard process", pid)
            continue
        KILLED.append(pid)
        r = subprocess.run(["taskkill", "/PID", str(pid), "/T", "/F"], capture_output=True, text=True)
        if r.returncode not in (0, 128):  # 128: already gone with its tree
            raise RuntimeError(f"taskkill failed for {pid} rc={r.returncode}")
    end = time.time() + 30
    while time.time() < end and listeners():
        time.sleep(1)
    if listeners():
        raise RuntimeError("port 9120 still busy after stopping the dashboard tree")
    end = time.time() + 30
    while time.time() < end and "Running" in ps(f"(Get-ScheduledTask -TaskName '{TASK}').State").stdout:
        time.sleep(1)
    r = ps(f"Start-ScheduledTask -TaskName '{TASK}'; if ($?) {{ 'ok' }}")
    if "ok" not in r.stdout:
        raise RuntimeError("Start-ScheduledTask failed")


def serve_routes():
    r = ts("serve", "status")
    if r.returncode != 0:
        raise RuntimeError("tailscale serve status failed")
    out = r.stdout.strip()
    return "" if out in ("No serve config", "") else out


def protect_owner_only(path):
    r = ps(f"icacls '{path}' /inheritance:r /grant:r \"$($env:USERNAME):(OI)(CI)F\" /T | Out-Null; $LASTEXITCODE")
    acl = ps(f"$a = Get-Acl '{path}'; '' + $a.AreAccessRulesProtected + ' ' + $a.Access.Count").stdout.split()
    if r.stdout.strip() != "0" or acl[:2] != ["True", "1"]:
        raise RuntimeError("backup ACL is not owner-only")


def check_state(ip, host):
    base = f"https://{host}"
    return {
        "listeners": ["loopback" if a == "127.0.0.1" else "non-loopback" for a, _ in listeners()],
        "old_cleartext": http_code(f"http://{ip}:{PORT}/api/status"),
        "https_status": http_code(f"{base}/api/status"),
        "https_profiles": http_code(f"{base}/api/profiles"),
        "https_sessions": http_code(f"{base}/api/sessions"),
        "https_config": http_code(f"{base}/api/config"),
        "https_ws": ws_code(f"{base}/api/ws"),
        # Invalid TLS: same Serve endpoint by address, whose certificate does not
        # match; curl must fail closed (no response code), never fall back.
        "invalid_tls": http_code(f"https://{ip}/api/status"),
        "serve_routes": bool(serve_routes()),
        "gateway": gateway_state(),
        "rtb": rtb_processes(),
        "terminal64_info": mt5_info(),
        # Engram RTB (collective memory, F5). The historical store on 7437 is
        # never contacted by RTB tooling.
        "engram_health": http_code("http://127.0.0.1:7447/health"),
    }


def load_config_text(path):
    """Decode config bytes. Universal newlines would rewrite CRLF as LF."""
    return path.read_bytes().decode("utf-8")


def insert_public_url(text, host):
    """Insert dashboard.public_url, keeping the file's newline style.

    `idx is None` is decided before any `idx + 1` use.
    """
    lines = text.splitlines(keepends=True)
    idx = next((i for i, l in enumerate(lines) if re.match(r"^dashboard:\s*(#.*)?$", l.rstrip("\r\n"))), None)
    if idx is None:
        raise RuntimeError("dashboard block not found or public_url already present")
    end_blk = next((j for j in range(idx + 1, len(lines)) if re.match(r"^[^\s#]", lines[j])), len(lines))
    if re.search(r"(?m)^\s+public_url\s*:", "".join(lines[idx + 1: end_blk])):
        raise RuntimeError("dashboard block not found or public_url already present")
    indent = "  "
    for l in lines[idx + 1:]:
        if l.strip() and not l.lstrip().startswith("#"):
            m = re.match(r"^(\s+)\S", l)
            if m:
                indent = m.group(1)
            break
    if lines[idx].endswith("\r\n"):
        nl = "\r\n"
    elif lines[idx].endswith("\r"):
        nl = "\r"
    else:
        nl = "\n"
    lines.insert(idx + 1, f'{indent}public_url: "https://{host}"{nl}')
    return "".join(lines)


USAGE = "usage: f2_dashboard_serve.py [--check | --rollback <backup dir>]"


def parse_invocation(argv):
    if argv == ["--check"]:
        return "check", None
    if len(argv) == 2 and argv[0] == "--rollback" and argv[1] and not argv[1].startswith("-"):
        return "rollback", argv[1]
    if not argv:
        return "apply", None
    return "usage", None


def on_failure(mutated, exc, rollback):
    """Abort before any write or restart. Roll back only after a mutation."""
    if not mutated:
        print("ABORT:", type(exc).__name__)
        return 2
    print("ROLLBACK:", type(exc).__name__)
    rollback()
    return 1


def config_without_public_url(text, host):
    """Remove only the line the batch added under `dashboard:`. Returns (text, removed)."""
    target = f'public_url: "https://{host}"'
    lines = text.splitlines(keepends=True)
    hits = [i for i, l in enumerate(lines) if l.strip() == target]
    if len(hits) > 1:
        raise RuntimeError("batch public_url line found more than once; inspect by hand")
    if not hits:
        return text, False
    del lines[hits[0]]
    return "".join(lines), True


def vbs_with_host(text, ip):
    """Undo only the launcher host change. Refuses a launcher that has batch 2's guard."""
    if "rtb_dashboard_guard.py" in text:
        raise RuntimeError("launcher has the batch-2 guard: roll back batch 2 first")
    loop, old = f"--host 127.0.0.1 --port {PORT}", f"--host {ip} --port {PORT}"
    if text.count(loop) == 1:
        return text.replace(loop, old)
    if text.count(old) == 1:
        return text
    raise RuntimeError("launcher dashboard line not found exactly once")


def serve_targets_dashboard(status):
    """True when Serve has exactly one proxy and it targets this Dashboard."""
    proxies = [l for l in status.splitlines() if "proxy" in l]
    return len(proxies) == 1 and f"http://127.0.0.1:{PORT}" in proxies[0]


def rollback_from(bdir, ip, gw_pid):
    """Route-scoped rollback of batch 1. Edits only what the batch changed, in the
    CURRENT files (a copy of each is kept first); validates everything before
    removing the Serve route or writing anything."""
    manifest = json.loads((bdir / "SHA256SUMS.json").read_text(encoding="utf-8"))
    vbs_rel = str(VBS.relative_to(HOME))
    for rel in ("config.yaml", vbs_rel):
        if rel not in manifest or sha(bdir / rel) != manifest[rel]:
            raise RuntimeError("backup payload does not match its manifest; nothing changed")
    host = dns_name()
    cfg_now, vbs_now = CFG.read_bytes(), VBS.read_bytes()
    new_cfg, _ = config_without_public_url(cfg_now.decode("utf-8"), host)
    new_vbs = vbs_with_host(vbs_now.decode("utf-8"), ip)
    if sha_bytes(new_vbs.encode("utf-8")) != manifest[vbs_rel]:
        raise RuntimeError("launcher differs from the batch-1 backup beyond the host; nothing changed")
    routes = serve_routes()
    if routes and not serve_targets_dashboard(routes):
        raise RuntimeError("Serve root route does not target this Dashboard; nothing changed")
    stamp = datetime.datetime.now(datetime.timezone.utc).strftime("%Y%m%dT%H%M%SZ")
    keep = bdir / f"pre-rollback-{stamp}"
    keep.mkdir()
    (keep / "config.yaml").write_bytes(cfg_now)
    (keep / VBS.name).write_bytes(vbs_now)
    if routes:
        r = ts("serve", "--bg", "--https=443", "--set-path=/", "off")
        if r.returncode or serve_routes():
            raise RuntimeError("Serve route could not be removed; stop and inspect")
    atomic_write(CFG, new_cfg.encode("utf-8"))
    atomic_write(VBS, new_vbs.encode("utf-8"))
    restart_dashboard()
    back = wait_listen(ip)
    gw = gateway_state()
    result = {"old_bind_back": back, "gateway_unchanged": gw["pid"] == gw_pid and gw["alive"],
              "serve_empty": not serve_routes()}
    print("ROLLBACK-RESULT", json.dumps(result))
    return 0 if all(result.values()) else 4


def main(argv=None):
    if argv is None:
        argv = sys.argv[1:]
    mode, arg = parse_invocation(argv)
    if mode == "usage":
        print(USAGE, file=sys.stderr)
        return 2

    host = dns_name()
    ip = ts_ip()
    def redact(s):
        s = s.replace(ip, "<tailscale-ip>").replace(host, "<host>.<tailnet>.ts.net")
        for var in ("LOCALAPPDATA", "USERPROFILE"):
            if os.environ.get(var):
                s = s.replace(os.environ[var], f"%{var}%")
        return s

    if mode == "check":
        print("CHECK", redact(json.dumps(check_state(ip, host))))
        return 0
    if mode == "rollback":
        return rollback_from(Path(arg), ip, gateway_state()["pid"])

    stamp = datetime.datetime.now(datetime.timezone.utc).strftime("%Y%m%dT%H%M%SZ")
    gw0 = gateway_state()
    pre = check_state(ip, host)
    print("PRE", redact(json.dumps(pre)))
    if not gw0["alive"] or not platforms_healthy(gw0["platforms"]):
        print("ABORT: gateway or platform states unavailable; nothing changed"); return 2
    if pre["listeners"] == ["loopback"] or pre["serve_routes"]:
        print("ABORT: already applied or half-applied. Inspect with --check; repair with "
              "--rollback <backup dir>. Nothing changed."); return 3
    if pre["listeners"] != ["non-loopback"]:
        print("ABORT: unexpected 9120 listener state; nothing changed"); return 2

    # 1. backup (owner-only, verified)
    bdir = Path(os.environ["USERPROFILE"]) / ".rtb-backups" / f"f2-{stamp}"
    bdir.parent.mkdir(parents=True, exist_ok=True)
    protect_owner_only(bdir.parent)  # before any copy (agy W-02)
    bdir.mkdir()
    files = [CFG, VBS] + sorted((HOME / "profiles").glob("*/config.yaml"))
    manifest = {}
    for f in files:
        rel = f.relative_to(HOME)
        dst = bdir / rel
        dst.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(f, dst)
        manifest[str(rel)] = sha(f)
        if sha(dst) != manifest[str(rel)]:
            raise RuntimeError(f"backup copy mismatch: {rel}")
    (bdir / "SHA256SUMS.json").write_text(json.dumps(manifest, indent=1), encoding="utf-8")
    print("BACKUP", redact(str(bdir)), len(manifest), "files")

    raw_cfg = load_config_text(CFG)
    raw_vbs = VBS.read_bytes().decode("utf-8")
    try:
        new_cfg = insert_public_url(raw_cfg, host)
        parsed = yaml.safe_load(new_cfg)
        if parsed.get("dashboard", {}).get("public_url") != f"https://{host}":
            raise RuntimeError("edited config.yaml does not parse to the expected public_url")
        if raw_vbs.count(f"--host {ip} --port {PORT}") != 1:
            raise RuntimeError("launcher line not found exactly once")
        new_vbs = raw_vbs.replace(f"--host {ip} --port {PORT}", f"--host 127.0.0.1 --port {PORT}")
    except Exception as exc:
        return on_failure(False, exc, lambda: None)

    mutated = False
    try:
        # 2. config, then launcher. Both were validated above; this is the first write.
        mutated = True
        atomic_write(CFG, new_cfg.encode("utf-8"))
        atomic_write(VBS, new_vbs.encode("utf-8"))

        # 3. restart only the standalone dashboard
        restart_dashboard()
        if not wait_listen("127.0.0.1"):
            raise RuntimeError("dashboard did not come back on 127.0.0.1")

        # 4. Tailscale Serve, one route
        if ts("serve", "--bg", "--https=443", "--set-path=/", f"http://127.0.0.1:{PORT}").returncode:
            raise RuntimeError("tailscale serve failed")
        time.sleep(4)

        post = check_state(ip, host)
        print("POST", redact(json.dumps(post)))
        print("INFO killed dashboard PIDs:", KILLED, "terminal64 (cyclic):", post["terminal64_info"])
        checks = {
            "only_loopback_9120": post["listeners"] == ["loopback"],
            "old_cleartext_refused": post["old_cleartext"] == "000",
            "invalid_tls_refused": post["invalid_tls"] == "000",
            "https_public_ok": post["https_status"] == "200",
            "https_protected_401": all(post[k] == "401" for k in ("https_profiles", "https_sessions", "https_config")),
            "https_ws_rejected": post["https_ws"] in ("401", "403"),
            "gateway_unchanged": post["gateway"]["pid"] == gw0["pid"] and post["gateway"]["alive"],
            "platforms_present_unchanged": platforms_healthy(post["gateway"]["platforms"])
                and post["gateway"]["platforms"] == gw0["platforms"],
            "prod01_rtb_unchanged": post["rtb"] == pre["rtb"],
            "engram_ok": post["engram_health"] == "200",
            "killed_only_dashboard": bool(KILLED),
            "serve_tailnet_only_one_route": post["serve_routes"] and "(tailnet only)" in serve_routes()
                and "funnel" not in serve_routes().lower() and serve_routes().count("proxy") == 1,
            "gateway_heartbeat_fresh": isinstance(post["gateway"]["state_age_s"], (int, float))
                and post["gateway"]["state_age_s"] <= 180,
        }
        print("CHECKS", json.dumps(checks))
        if not all(checks.values()):
            raise RuntimeError("verification failed: " + ",".join(k for k, v in checks.items() if not v))
    except BaseException as exc:  # failure after a write, restart, or serve rolls back
        return on_failure(mutated, exc, lambda: rollback_from(bdir, ip, gw0["pid"]))
    print("F2 BATCH OK; backup:", redact(str(bdir)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
