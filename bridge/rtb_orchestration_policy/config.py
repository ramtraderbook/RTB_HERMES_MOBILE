"""Fail-closed orchestration policy configuration."""
import os
from pathlib import Path
from dataclasses import dataclass

class ConfigError(ValueError):
    pass

@dataclass(frozen=True)
class PolicyConfig:
    profiles: dict
    global_max_active: int
    max_hops: int

def load(raw):
    if not isinstance(raw, dict) or set(raw) != {"profiles", "global_max_active", "max_hops"}:
        raise ConfigError("Invalid configuration shape")
    for key, minimum in (("global_max_active", 0), ("max_hops", 1)):
        if type(raw[key]) is not int or raw[key] < minimum:
            raise ConfigError("Invalid limit")
    profiles = raw["profiles"]
    if not isinstance(profiles, dict) or not profiles:
        raise ConfigError("Invalid profiles")
    homes = set()
    for name, profile in profiles.items():
        if not isinstance(name, str) or not name.strip() or not isinstance(profile, dict) or set(profile) != {"home_key", "delegates_to", "max_active"}:
            raise ConfigError("Invalid profile")
        home = profile["home_key"]
        delegates = profile["delegates_to"]
        if not isinstance(home, str) or not home.strip() or home in homes:
            raise ConfigError("Invalid home key")
        homes.add(home)
        if not isinstance(delegates, list) or any(not isinstance(x, str) or not x.strip() for x in delegates):
            raise ConfigError("Invalid delegates")
        if type(profile["max_active"]) is not int or profile["max_active"] < 0:
            raise ConfigError("Invalid profile limit")
    return PolicyConfig({name: {**profile, "delegates_to": list(profile["delegates_to"])} for name, profile in profiles.items()}, raw["global_max_active"], raw["max_hops"])

def default_config_path(env):
    env = env or {}
    explicit = env.get("RTB_ORCH_POLICY_CONFIG")
    base = explicit or env.get("LOCALAPPDATA")
    if not isinstance(base, str) or not os.path.isabs(base):
        raise ConfigError("An absolute config path is required")
    return Path(base) if explicit else Path(base) / "rtb-engram" / "orchestration.json"
