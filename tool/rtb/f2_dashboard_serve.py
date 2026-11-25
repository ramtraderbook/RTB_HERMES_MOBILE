"""RTB F2 batch: standalone Hermes Dashboard to loopback behind Tailscale Serve HTTPS.

Owner-approved batch (docs/f2-change-batch.md). Never prints config contents or secrets.
Rolls back automatically if any verification fails.
"""
import datetime, hashlib, json, os, re, shutil, socket, subprocess, sys, time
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
             f"-and $_.CommandLine -match '--port {PORT}' }} | ForEach-Object {{ $_.ProcessId }}").stdout
    return [int(x) for x in out.split() if x.isdigit()]


def gateway_state():
    pid_file = HOME / "gateway.pid"
    raw = pid_file.read_text(encoding="utf-8").strip() if pid_file.exists() else ""
    m = re.search(r"\d+", raw)
    pid = int(m.group()) if m else None
    alive = bool(pid) and str(pid) in ps(f"Get-Process -Id {pid} -ErrorAction SilentlyContinue | % Id").stdout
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
    # terminal64 (RTB-MT5 runs) starts and exits every few seconds on its own:
    # only long-lived services are compared; terminal64 is reported separately.
    out = ps("Get-Process | Where-Object { $_.ProcessName -match 'engram' } | Group-Object ProcessName | "
             "ForEach-Object { $_.Name + '=' + $_.Count }").stdout
    return sorted(out.split())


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


def restart_dashboard():
    gw = gateway_state()["pid"]
    # The dashboard runs as a 3-process chain (venv launcher -> interpreter ->
    # listener); kill each matched process tree plus the 9120 owner. Never the gateway.
    targets = set(dashboard_pids()) | {int(p) for _, p in listeners() if p.isdigit()}
    targets.discard(gw)
    for pid in sorted(targets):
        cmd = ps(f"(Get-CimInstance Win32_Process -Filter 'ProcessId={pid}').CommandLine").stdout
        if "dashboard" not in cmd or "gateway" in cmd:
            print("SKIP-KILL unexpected process", pid)
            continue
        KILLED.append(pid)
        subprocess.run(["taskkill", "/PID", str(pid), "/T", "/F"], capture_output=True, text=True)
    end = time.time() + 30
    while time.time() < end and listeners():
        time.sleep(1)
    ps(f"Start-ScheduledTask -TaskName '{TASK}'")


def main():
    log = {}
    host = dns_name()
    ip = ts_ip()
    redact = lambda s: s.replace(ip, "<tailscale-ip>").replace(host, "<host>.<tailnet>.ts.net")
    stamp = datetime.datetime.now(datetime.timezone.utc).strftime("%Y%m%dT%H%M%SZ")
    gw0 = gateway_state()
    log["pre"] = {"gateway": gw0, "rtb": rtb_processes(), "listeners": [[redact(a), p] for a, p in listeners()],
                  "engram_health": http_code("http://127.0.0.1:7437/health"),
                  "old_profiles": http_code(f"http://{ip}:{PORT}/api/profiles")}
    print("PRE", json.dumps(log["pre"]))
    if not gw0["alive"] or not any(l[0] == ip for l in listeners()):
        print("ABORT: unexpected pre-state; nothing changed"); return 2
    if ts("serve", "status").stdout.strip() not in ("No serve config", ""):
        print("ABORT: Serve already has routes; nothing changed"); return 2

    # 1. backup (owner-only)
    bdir = Path(os.environ["USERPROFILE"]) / ".rtb-backups" / f"f2-{stamp}"
    bdir.mkdir(parents=True)
    files = [CFG, VBS] + sorted((HOME / "profiles").glob("*/config.yaml"))
    manifest = {}
    for f in files:
        rel = f.relative_to(HOME)
        dst = bdir / rel
        dst.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(f, dst)
        manifest[str(rel)] = sha(f)
        assert sha(dst) == manifest[str(rel)]
    (bdir / "SHA256SUMS.json").write_text(json.dumps(manifest, indent=1), encoding="utf-8")
    ps(f"icacls '{bdir.parent}' /inheritance:r /grant:r \"$env:USERNAME:(OI)(CI)F\" | Out-Null")
    print("BACKUP", redact(str(bdir)), len(manifest), "files")

    def rollback(reason):
        print("ROLLBACK:", reason)
        ts("serve", "--bg", "--https=443", "--set-path=/", "off")
        shutil.copy2(bdir / "config.yaml", CFG)
        shutil.copy2(bdir / VBS.relative_to(HOME), VBS)
        assert sha(CFG) == manifest["config.yaml"] and sha(VBS) == manifest[str(VBS.relative_to(HOME))]
        restart_dashboard()
        ok = wait_listen(ip)
        print("ROLLBACK-RESULT", {"old_bind_back": ok, "gateway": gateway_state()["pid"] == gw0["pid"],
                                  "serve": ts("serve", "status").stdout.strip()[:40]})
        return 1

    # 2. config: dashboard.public_url under the existing dashboard: block
    text = CFG.read_text(encoding="utf-8")
    lines = text.splitlines(keepends=True)
    idx = next((i for i, l in enumerate(lines) if re.match(r"^dashboard:\s*(#.*)?$", l.rstrip("\r\n"))), None)
    if idx is None or re.search(r"(?m)^\s+public_url\s*:", "".join(lines[idx + 1: idx + 40])):
        return rollback("dashboard block not found or public_url already present")
    indent = "  "
    for l in lines[idx + 1:]:
        if l.strip() and not l.lstrip().startswith("#"):
            m = re.match(r"^(\s+)\S", l)
            if m:
                indent = m.group(1)
            break
    nl = "\r\n" if lines[idx].endswith("\r\n") else "\n"
    lines.insert(idx + 1, f'{indent}public_url: "https://{host}"{nl}')
    CFG.write_text("".join(lines), encoding="utf-8", newline="")

    # 3. launcher: --host <ip> -> --host 127.0.0.1
    vbs = VBS.read_bytes().decode("utf-8", errors="strict")
    if vbs.count(f"--host {ip} --port {PORT}") != 1:
        return rollback("launcher line not found exactly once")
    VBS.write_bytes(vbs.replace(f"--host {ip} --port {PORT}", f"--host 127.0.0.1 --port {PORT}").encode("utf-8"))

    # 4. restart only the standalone dashboard
    restart_dashboard()
    if not wait_listen("127.0.0.1"):
        return rollback("dashboard did not come back on 127.0.0.1")

    # 5. Tailscale Serve, one route
    r = ts("serve", "--bg", "--https=443", "--set-path=/", f"http://127.0.0.1:{PORT}")
    if r.returncode:
        return rollback(f"tailscale serve failed rc={r.returncode}")
    time.sleep(4)

    # verification
    base = f"https://{host}"
    post = {
        "listeners": [[redact(a), p] for a, p in listeners()],
        "old_cleartext": http_code(f"http://{ip}:{PORT}/api/status"),
        "https_status": http_code(f"{base}/api/status"),
        "https_profiles": http_code(f"{base}/api/profiles"),
        "https_sessions": http_code(f"{base}/api/sessions"),
        "https_config": http_code(f"{base}/api/config"),
        "https_ws": ws_code(f"{base}/api/ws"),
        "gateway": gateway_state(),
        "rtb": rtb_processes(),
        "engram_health": http_code("http://127.0.0.1:7437/health"),
        "serve": redact(ts("serve", "status").stdout.strip()),
    }
    print("POST", json.dumps(post))
    checks = {
        "only_loopback_9120": bool(post["listeners"]) and all(a == "127.0.0.1" for a, _ in post["listeners"]),
        "old_cleartext_refused": post["old_cleartext"] == "000",
        "https_public_ok": post["https_status"] == "200",
        "https_protected_401": all(post[k] == "401" for k in ("https_profiles", "https_sessions", "https_config")),
        "https_ws_rejected": post["https_ws"] in ("401", "403"),
        "gateway_unchanged": post["gateway"]["pid"] == gw0["pid"] and post["gateway"]["alive"],
        "platforms_unchanged": post["gateway"]["platforms"] == gw0["platforms"],
        "rtb_unchanged": post["rtb"] == log["pre"]["rtb"],
        "engram_ok": post["engram_health"] == "200",
        "killed_only_dashboard": bool(KILLED),
    }
    print("INFO terminal64 is cyclic and not compared; killed dashboard PIDs:", KILLED)
    print("CHECKS", json.dumps(checks))
    if not all(checks.values()):
        return rollback("verification failed: " + ",".join(k for k, v in checks.items() if not v))
    print("F2 BATCH OK; backup:", redact(str(bdir)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
