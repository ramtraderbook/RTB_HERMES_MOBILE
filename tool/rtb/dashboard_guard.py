"""Launch guard for the loopback Hermes Dashboard behind Tailscale Serve.

Judgment Day F2, S2: at Hermes 8545feeb a dashboard bound to 127.0.0.1 only
requires sign-in when the resolved public URL is a non-loopback host. If
`dashboard.public_url` disappeared, the next start would serve the dashboard
without sign-in, and Tailscale Serve would publish it to the tailnet.

The launcher (.vbs) runs this guard with the Hermes venv before starting the
dashboard. Exit 0 allows the start. Any refusal removes the Serve route and
exits 3, so the dashboard stays down and unpublished until fixed.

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


def main():
    try:
        url = _resolve()
    except Exception:
        url = ""
    ok, reason = evaluate(url, os.environ)
    if ok:
        print("dashboard-guard: ok")
        return 0
    print(f"dashboard-guard: refused ({reason}); removing the Tailscale Serve route")
    subprocess.run([TAILSCALE, "serve", "--bg", "--https=443", "--set-path=/", "off"],
                   capture_output=True, text=True)
    return 3


if __name__ == "__main__":
    sys.exit(main())
