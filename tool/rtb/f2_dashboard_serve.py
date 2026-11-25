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


def rtb_processes():
    """PROD-01 stable state: Engram process count, RTB scheduled-task states and
    whether RTB-Flow Data (127.0.0.1:8000) is listening. terminal64 (RTB-MT5
    runs) starts and exits every few seconds on its own and is reported only."""
    engram = ps("(Get-Process -Name engram -ErrorAction SilentlyContinue | Measure-Object).Count").stdout.strip()
    tasks = ps("Get-ScheduledTask | Where-Object { $_.TaskName -match 'RTB' } | Sort-Object TaskName | "
               "ForEach-Object { $_.TaskName + '=' + $_.State }").stdout.splitlines()
    data = ps("[bool](Get-NetTCPConnection -State Listen -LocalPort 8000 -ErrorAction SilentlyContinue)").stdout.strip()
    return {"engram": engram, "rtb_tasks": [t.strip() for t in tasks if t.strip()], "rtb_flow_data_8000": data}


def mt5_info():
    return ps("(Get-Process -Name terminal64 -ErrorAction SilentlyContinue | Measure-Object).Count").stdout.strip()


def atomic_write(path, data):
    tmp = path.with_name(path.name + ".rtb-tmp")
    tmp.write_bytes(data)
    os.replace(tmp, path)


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


def restart_dashboard():
    gw = gateway_state()["pid"]
    owners = {int(p) for _, p in listeners() if p.isdigit()}
    targets = set(dashboard_pids()) | owners
    targets.discard(gw)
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
    out = ts("serve", "status").stdout.strip()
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
        "engram_health": http_code("http://127.0.0.1:7437/health"),
    }


def rollback_from(bdir, ip, gw_pid):
    """Route-scoped rollback from a backup made by this script. Verified."""
    manifest = json.loads((bdir / "SHA256SUMS.json").read_text(encoding="utf-8"))
    vbs_rel = str(VBS.relative_to(HOME))
    if serve_routes():
        r = ts("serve", "--bg", "--https=443", "--set-path=/", "off")
        if r.returncode or serve_routes():
            raise RuntimeError("Serve route could not be removed; stop and inspect")
    atomic_write(CFG, (bdir / "config.yaml").read_bytes())
    atomic_write(VBS, (bdir / vbs_rel).read_bytes())
    if sha(CFG) != manifest["config.yaml"] or sha(VBS) != manifest[vbs_rel]:
        raise RuntimeError("restored files do not match the backup manifest")
    restart_dashboard()
    back = wait_listen(ip)
    gw = gateway_state()
    result = {"old_bind_back": back, "gateway_unchanged": gw["pid"] == gw_pid and gw["alive"],
              "serve_empty": not serve_routes()}
    print("ROLLBACK-RESULT", json.dumps(result))
    return 0 if all(result.values()) else 4


def main():
    host = dns_name()
    ip = ts_ip()
    def redact(s):
        s = s.replace(ip, "<tailscale-ip>").replace(host, "<host>.<tailnet>.ts.net")
        for var in ("LOCALAPPDATA", "USERPROFILE"):
            if os.environ.get(var):
                s = s.replace(os.environ[var], f"%{var}%")
        return s

    if len(sys.argv) > 1 and sys.argv[1] == "--check":
        print("CHECK", redact(json.dumps(check_state(ip, host))))
        return 0
    if len(sys.argv) > 2 and sys.argv[1] == "--rollback":
        return rollback_from(Path(sys.argv[2]), ip, gateway_state()["pid"])

    stamp = datetime.datetime.now(datetime.timezone.utc).strftime("%Y%m%dT%H%M%SZ")
    gw0 = gateway_state()
    pre = check_state(ip, host)
    print("PRE", redact(json.dumps(pre)))
    if not gw0["alive"] or not gw0["platforms"]:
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

    try:
        # 2. config: dashboard.public_url under the existing dashboard: block
        lines = CFG.read_text(encoding="utf-8").splitlines(keepends=True)
        idx = next((i for i, l in enumerate(lines) if re.match(r"^dashboard:\s*(#.*)?$", l.rstrip("\r\n"))), None)
        end_blk = next((j for j in range(idx + 1, len(lines)) if re.match(r"^[^\s#]", lines[j])), len(lines))
        if idx is None or re.search(r"(?m)^\s+public_url\s*:", "".join(lines[idx + 1: end_blk])):
            raise RuntimeError("dashboard block not found or public_url already present")
        indent = "  "
        for l in lines[idx + 1:]:
            if l.strip() and not l.lstrip().startswith("#"):
                m = re.match(r"^(\s+)\S", l)
                if m:
                    indent = m.group(1)
                break
        nl = "\r\n" if lines[idx].endswith("\r\n") else "\n"
        lines.insert(idx + 1, f'{indent}public_url: "https://{host}"{nl}')
        new_cfg = "".join(lines)
        parsed = yaml.safe_load(new_cfg)
        if parsed.get("dashboard", {}).get("public_url") != f"https://{host}":
            raise RuntimeError("edited config.yaml does not parse to the expected public_url")
        atomic_write(CFG, new_cfg.encode("utf-8"))

        # 3. launcher: --host <ip> -> --host 127.0.0.1
        vbs = VBS.read_bytes().decode("utf-8")
        if vbs.count(f"--host {ip} --port {PORT}") != 1:
            raise RuntimeError("launcher line not found exactly once")
        atomic_write(VBS, vbs.replace(f"--host {ip} --port {PORT}", f"--host 127.0.0.1 --port {PORT}").encode("utf-8"))

        # 4. restart only the standalone dashboard
        restart_dashboard()
        if not wait_listen("127.0.0.1"):
            raise RuntimeError("dashboard did not come back on 127.0.0.1")

        # 5. Tailscale Serve, one route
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
            "platforms_present_unchanged": bool(post["gateway"]["platforms"]) and post["gateway"]["platforms"] == gw0["platforms"],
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
    except BaseException as exc:  # any failure after the backup, incl. Ctrl+C, rolls back
        print("ROLLBACK:", redact(str(exc)))
        rollback_from(bdir, ip, gw0["pid"])
        return 1
    print("F2 BATCH OK; backup:", redact(str(bdir)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
