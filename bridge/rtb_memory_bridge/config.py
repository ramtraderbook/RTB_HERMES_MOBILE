"""Fail-closed configuration for the memory bridge."""
import os
from pathlib import Path

from dataclasses import dataclass, field
from urllib.parse import urlsplit


class ConfigError(ValueError):
    """The bridge configuration is invalid."""


@dataclass(frozen=True)
class BridgeConfig:
    url: str
    token: str = field(repr=False)
    store_id: str
    profiles: dict
    dashboard_users: list = field(default_factory=list)


def _shape(value, required, optional=()):
    if not isinstance(value, dict) or not set(required).issubset(value) or any(
        key not in required and key not in optional for key in value
    ):
        raise ConfigError("Invalid configuration shape or unknown key")


def load(raw: dict, env: dict) -> BridgeConfig:
    _shape(raw, ("store", "profiles"), ("owner",))
    owner = raw.get("owner", {"dashboard_users": []})
    _shape(owner, ("dashboard_users",))
    users = owner["dashboard_users"]
    if not isinstance(users, list) or any(not isinstance(user, str) or not user.strip() for user in users):
        raise ConfigError("Invalid dashboard users")
    store = raw["store"]
    _shape(store, ("url",), ("token_env", "token_file", "store_id"))
    url = store["url"]
    try:
        if not isinstance(url, str) or any(c.isspace() or ord(c) < 32 for c in url):
            raise ValueError
        parsed = urlsplit(url)
        port = parsed.port
        if (parsed.scheme != "http" or parsed.hostname != "127.0.0.1"
                or parsed.username is not None or parsed.password is not None
                or port is None or not 1 <= port <= 65535 or port == 7437
                or parsed.path not in ("", "/") or parsed.query or parsed.fragment):
            raise ValueError
    except ValueError:
        raise ConfigError("Invalid store URL") from None
    # Exactly one token source: an environment variable or an owner-only file.
    if ("token_env" in store) == ("token_file" in store):
        raise ConfigError("Configure exactly one of token_env or token_file")
    if "token_env" in store:
        name = store["token_env"]
        if not isinstance(name, str) or not name.strip() or not isinstance(env, dict):
            raise ConfigError("Invalid token environment variable")
        token = env.get(name)
        if not isinstance(token, str) or not token.strip():
            raise ConfigError("Missing token in environment")
    else:
        token_path = store["token_file"]
        if not isinstance(token_path, str) or not os.path.isabs(token_path):
            raise ConfigError("Invalid token file path")
        try:
            token = Path(token_path).read_text(encoding="utf-8").strip()
        except OSError:
            raise ConfigError("Token file is not readable") from None
        if not token:
            raise ConfigError("Token file is empty")
    store_id = store.get("store_id")
    if not isinstance(store_id, str) or not store_id.strip():
        raise ConfigError("Invalid store ID")
    profiles = raw["profiles"]
    if not isinstance(profiles, dict) or not profiles:
        raise ConfigError("Profiles must be a non-empty dictionary")
    home_keys = set()
    for profile_name, profile in profiles.items():
        if not isinstance(profile_name, str) or not profile_name.strip():
            raise ConfigError("Invalid profile name")
        _shape(profile, ("read_domains", "write_domains", "publication"), ("home_key",))
        if "home_key" in profile:
            home_key = profile["home_key"]
            if not isinstance(home_key, str) or not home_key.strip() or home_key in home_keys:
                raise ConfigError("Invalid or duplicate home key")
            home_keys.add(home_key)
        for key in ("read_domains", "write_domains"):
            domains = profile[key]
            if not isinstance(domains, list) or any(not isinstance(x, str) or not x.strip() for x in domains):
                raise ConfigError("Invalid profile domains")
        if profile["publication"] not in ("off", "explicit", "review"):
            raise ConfigError("Invalid publication mode")
    return BridgeConfig(url, token, store_id, profiles, list(users))


def default_config_path(env):
    """RTB_MEMORY_BRIDGE_CONFIG if set, else %LOCALAPPDATA%\rtb-engram\bridge.json."""
    explicit = (env or {}).get("RTB_MEMORY_BRIDGE_CONFIG")
    base = explicit or (env or {}).get("LOCALAPPDATA")
    if not isinstance(base, str) or not os.path.isabs(base):
        raise ConfigError("An absolute config path is required")
    return Path(base) if explicit else Path(base) / "rtb-engram" / "bridge.json"
