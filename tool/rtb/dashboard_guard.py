"""Launch guard for the loopback Hermes Dashboard behind Tailscale Serve.

Judgment Day F2, S2: at Hermes 8545feeb a dashboard bound to 127.0.0.1 only
requires sign-in when the resolved public URL is a non-loopback host. If
`dashboard.public_url` disappeared, the next start would serve the dashboard
without sign-in, and Tailscale Serve would publish it to the tailnet.

The launcher (.vbs) runs this guard with the Hermes venv before starting the
dashboard. Exit 0 allows the start. A refusal exits 3 and the dashboard stays
down. When `tailscale serve status` shows exactly one proxy and it targets
http://127.0.0.1:9120, the guard removes that route and checks the result.
Any other published route is left in place. If status or removal fails, or
tailscale cannot be started, it prints a recovery command and does not claim
the route is gone. When status shows no route, it does not call `serve off`
again, so a restarted task does not repeat removal.

The public URL is resolved with Hermes's own `resolve_public_url`, so the check
matches the rule that drives the sign-in gate. The URL is never printed.
"""
import ipaddress
import os
import subprocess
import sys
from urllib.parse import urlsplit

TAILSCALE = r"C:\Program Files\Tailscale\tailscale.exe"


def _is_loopback(host):
    if host in ("localhost",) or host.endswith(".localhost"):
        return True
    try:
        return ipaddress.ip_address(host).is_loopback
    except ValueError:
        return False


def evaluate(url, env):
    """Return (allowed, reason). `reason` never contains the URL."""
    if env.get("HERMES_DESKTOP", "").strip() == "1":
        return False, "desktop_exemption_set"
    if not url:
        return False, "public_url_missing"
    parts = urlsplit(url)
    if parts.scheme != "https":
        return False, "public_url_not_https"
    if not parts.hostname or _is_loopback(parts.hostname.lower()):
        return False, "public_url_loopback"
    return True, "ok"


def _resolve():
    from hermes_cli.dashboard_auth.prefix import resolve_public_url

    return resolve_public_url()


_OFF = ("serve", "--bg", "--https=443", "--set-path=/", "off")


def _recovery(tailscale):
    return "recovery: " + subprocess.list2cmdline([tailscale, *_OFF])


def _status_text(result):
    return (result.stdout or "").strip()


def _no_route(result):
    return result.returncode == 0 and _status_text(result) in ("", "No serve config")


def _targets_this_dashboard(status_text):
    proxies = [line for line in status_text.splitlines() if "proxy" in line]
    return len(proxies) == 1 and "http://127.0.0.1:9120" in proxies[0]


def _call(run, cmd):
    try:
        return run(cmd, capture_output=True, text=True)
    except OSError:
        return None


def _refuse(reason, run, tailscale):
    """Remove this dashboard's route once. Leave every other Serve route alone."""
    recovery = _recovery(tailscale)

    def cannot_start():
        print(f"dashboard-guard: refused ({reason}); tailscale command failed to start")
        print(recovery)
        return 3

    status = _call(run, [tailscale, "serve", "status"])
    if status is None:
        return cannot_start()
    if status.returncode != 0:
        print(f"dashboard-guard: refused ({reason}); tailscale serve status failed")
        print(recovery)
        return 3
    if _no_route(status):
        print(f"dashboard-guard: refused ({reason}); Serve route already absent")
        return 3
    if not _targets_this_dashboard(_status_text(status)):
        print(f"dashboard-guard: refused ({reason}); Serve route is not http://127.0.0.1:9120")
        print(recovery)
        return 3
    off = _call(run, [tailscale, *_OFF])
    if off is None:
        return cannot_start()
    if off.returncode != 0:
        print(f"dashboard-guard: refused ({reason}); Serve route removal failed")
        print(recovery)
        return 3
    after = _call(run, [tailscale, "serve", "status"])
    if after is None:
        return cannot_start()
    if not _no_route(after):
        print(f"dashboard-guard: refused ({reason}); Serve route still present")
        print(recovery)
        return 3
    print(f"dashboard-guard: refused ({reason}); Serve route removed")
    return 3


def main(env=None, resolve=None, run=None, tailscale=None):
    env = os.environ if env is None else env
    resolve = _resolve if resolve is None else resolve
    run = subprocess.run if run is None else run
    tailscale = TAILSCALE if tailscale is None else tailscale
    try:
        url = resolve()
    except Exception:
        url = ""
    ok, reason = evaluate(url, env)
    if ok:
        print("dashboard-guard: ok")
        return 0
    return _refuse(reason, run, tailscale)


if __name__ == "__main__":
    sys.exit(main())
