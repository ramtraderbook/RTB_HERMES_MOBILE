"""Pure delegation authorization and target resolution."""
from dataclasses import dataclass

@dataclass(frozen=True)
class Decision:
    allowed: bool
    reason: str

class Policy:
    def __init__(self, config):
        self.config = config

    def authorize(self, caller, target, active_by_profile, active_total):
        profiles = self.config.profiles
        if caller not in profiles or target not in profiles:
            return Decision(False, "unknown profile")
        if caller == target:
            return Decision(False, "self-delegation")
        delegates = profiles[caller]["delegates_to"]
        if "*" not in delegates and target not in delegates:
            return Decision(False, f"not authorized to delegate to {target}")
        if (profiles[target]["max_active"] is not None and active_by_profile.get(target, 0) >= profiles[target]["max_active"]) or (self.config.global_max_active is not None and active_total >= self.config.global_max_active):
            return Decision(False, "quota")
        return Decision(True, "allowed")

def resolve_target(raw, known_profiles, aliases):
    if not isinstance(raw, str) or not raw.strip():
        return None
    key = raw.strip().removeprefix("@").casefold()
    matches = {name for name in known_profiles if isinstance(name, str) and name.casefold() == key}
    for alias, target in aliases.items():
        if isinstance(alias, str) and alias.removeprefix("@").casefold() == key:
            matches.update(name for name in known_profiles if isinstance(target, str) and name.casefold() == target.casefold())
    return next(iter(matches)) if len(matches) == 1 else None
