"""Fail-closed orchestration policy configuration."""
import os
from pathlib import Path
from dataclasses import dataclass

class ConfigError(ValueError):
    pass

@dataclass(frozen=True)
class PolicyConfig:
    profiles: dict
    global_max_active: int | None
    max_hops: int

def load(raw):
    if not isinstance(raw, dict) or not {"profiles", "max_hops"} <= set(raw) or set(raw) - {"profiles", "global_max_active", "max_hops"}:
        raise ConfigError("Invalid configuration shape")
    for key, minimum in (("global_max_active", 0), ("max_hops", 1)):
        value = raw.get(key)
        if (key == "max_hops" or value is not None) and (type(value) is not int or value < minimum):
            raise ConfigError("Invalid limit")
    profiles = raw["profiles"]
    if not isinstance(profiles, dict) or not profiles:
        raise ConfigError("Invalid profiles")
    homes = set()
    names = set()
    for name, profile in profiles.items():
        if not isinstance(name, str) or not name.strip() or not isinstance(profile, dict) or (not {"home_key", "delegates_to"} <= set(profile) or set(profile) - {"home_key", "delegates_to", "max_active"}):
            raise ConfigError("Invalid profile")
        canonical = name.lower()
        if canonical in names:
            raise ConfigError("Invalid profile")
        names.add(canonical)
        home = profile["home_key"]
        delegates = profile["delegates_to"]
        if not isinstance(home, str) or not home.strip() or os.path.normcase(home) in homes:
            raise ConfigError("Invalid home key")
        homes.add(os.path.normcase(home))
        if not isinstance(delegates, list) or any(not isinstance(x, str) or not x.strip() for x in delegates):
            raise ConfigError("Invalid delegates")
        if profile.get("max_active") is not None and (type(profile["max_active"]) is not int or profile["max_active"] < 0):
            raise ConfigError("Invalid profile limit")
    return PolicyConfig({name.lower(): {**profile, "home_key": os.path.normcase(profile["home_key"]), "max_active": profile.get("max_active"), "delegates_to": [delegate.lower() for delegate in profile["delegates_to"]]} for name, profile in profiles.items()}, raw.get("global_max_active"), raw["max_hops"])

def default_config_path(env):
    env = env or {}
    explicit = env.get("RTB_ORCH_POLICY_CONFIG")
    base = explicit or env.get("LOCALAPPDATA")
    if not isinstance(base, str) or not os.path.isabs(base):
        raise ConfigError("An absolute config path is required")
    return Path(base) if explicit else Path(base) / "rtb-engram" / "orchestration.json"
