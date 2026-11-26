from dataclasses import dataclass
from typing import Literal


@dataclass(frozen=True)
class Decision:
    allowed: bool
    reason: str
    review: bool = False


class Router:
    def __init__(self, profiles: dict[str, dict]):
        self.profiles = profiles

    def check(self, profile: str, action: Literal['read', 'publish'], domain: str) -> Decision:
        policy = self.profiles.get(profile)
        if policy is None:
            return Decision(False, 'Unknown profile')
        if not domain:
            return Decision(False, 'Domain is required')
        if action == 'read':
            domains = policy.get('read_domains', [])
            allowed = domain in domains or '*' in domains
            return Decision(allowed, 'Read allowed' if allowed else 'Read domain denied')
        if action == 'publish':
            domains = policy.get('write_domains', [])
            mode = policy.get('publication')
            if mode not in ('explicit', 'review') or not (domain in domains or '*' in domains):
                return Decision(False, 'Publication denied')
            return Decision(True, 'Publication requires review' if mode == 'review' else 'Publication allowed', mode == 'review')
        return Decision(False, 'Unknown action')
