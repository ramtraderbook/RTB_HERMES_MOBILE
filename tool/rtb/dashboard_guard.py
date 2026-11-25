"""Launch guard for the loopback Hermes Dashboard behind Tailscale Serve.

Judgment Day F2, S2: at Hermes 8545feeb a dashboard bound to 127.0.0.1 only
requires sign-in when the resolved public URL is a non-loopback host. If
`dashboard.public_url` disappeared, the next start would serve the dashboard
without sign-in, and Tailscale Serve would publish it to the tailnet.

The launcher (.vbs) runs this guard with the Hermes venv before starting the
dashboard. Exit 0 allows the start. A refusal exits 3 and the dashboard stays
down. When `tailscale serve status` shows a route, the guard removes it and
checks that command's result. If status or removal fails, it prints a recovery
command and does not claim the route is gone. When status shows no route, it
does not call `serve off` again, so a restarted task does not repeat removal.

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


def _refuse(reason, run, tailscale):
    """Remove a published route once. A later restart must not remove it again."""
    recovery = _recovery(tailscale)
    status = run([tailscale, "serve", "status"], capture_output=True, text=True)
    if status.returncode != 0:
        print(f"dashboard-guard: refused ({reason}); tailscale serve status failed")
        print(recovery)
        return 3
    if _no_route(status):
        print(f"dashboard-guard: refused ({reason}); Serve route already absent")
        return 3
    off = run([tailscale, *_OFF], capture_output=True, text=True)
    if off.returncode != 0:
        print(f"dashboard-guard: refused ({reason}); Serve route removal failed")
        print(recovery)
        return 3
    after = run([tailscale, "serve", "status"], capture_output=True, text=True)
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
