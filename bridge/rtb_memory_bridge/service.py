"""BridgeService: the four bridge operations over ACL, filter, outbox and Engram RTB.

The principal (profile) is always supplied by the caller from the trusted
Hermes registration context; tool arguments can never change it.
"""
import hashlib
import time

try:  # package import (Hermes)
    from . import publication_filter
    from .engram_client import StoreIdentityError
except ImportError:  # plugin directory on sys.path (unit tests)
    import publication_filter
    from engram_client import StoreIdentityError

UNAVAILABLE = "memoria compartida temporalmente no disponible"
PROJECT = "rtb"


def _key(principal, domain, title, content):
    raw = "|".join((principal, domain, title, content)).encode("utf-8")
    return hashlib.sha256(raw).hexdigest()


def _topic(domain, key):
    return f"rtb/{domain}/{key}"


def _domain_of(observation):
    parts = str(observation.get("topic_key") or "").split("/")
    return parts[1] if len(parts) == 3 and parts[0] == "rtb" else None


class BridgeService:
    def __init__(self, config, router, outbox, client, *, clock=time.time):
        self.config = config
        self.router = router
        self.outbox = outbox
        self.client = client
        self.clock = clock

    def publish(self, principal, args, kwargs):
        title = str(args.get("title") or "")
        content = str(args.get("content") or "")
        domain = str(args.get("domain") or "")
        decision = self.router.check(principal, "publish", domain)
        if not decision.allowed:
            return {"status": "denied", "reasons": [decision.reason]}
        checked = publication_filter.check(title, content, private=bool(args.get("private", False)))
        if not checked.ok:
            return {"status": "rejected", "reasons": list(checked.reasons)}
        provenance = {
            "profile": principal,
            "domain": domain,
            "session_id": kwargs.get("session_id"),
            "conversation_id": kwargs.get("conversation_id"),
            "task_id": kwargs.get("task_id"),
            "claimed_source": args.get("source"),
            "time": self.clock(),
        }
        key = _key(principal, domain, title, content)
        self.outbox.enqueue(key, principal, domain, title, content, provenance, review=decision.review)
        return {"status": "review" if decision.review else "queued", "reasons": []}

    def _available(self):
        try:
            self.client.ensure_store_identity(self.config.store_id)
            return True
        except (StoreIdentityError, OSError, ValueError):
            return False

    def deliver_pending(self, now=None):
        if not self._available():
            return {"status": "unavailable", "message": UNAVAILABLE, "published": 0, "failed": 0}
        published = failed = 0
        for entry in self.outbox.pending(self.clock() if now is None else now):
            p = entry["provenance"]
            footer = (f"\n\n---\nprofile: {p.get('profile')} | domain: {p.get('domain')} | "
                      f"session: {p.get('session_id')} | conversation: {p.get('conversation_id')}")
            if p.get("claimed_source"):
                footer += f" | claimed_source: {p['claimed_source']}"
            try:
                saved = self.client.save(entry["title"], entry["content"] + footer, project=PROJECT,
                                         type="discovery", topic_key=_topic(entry["domain"], entry["idempotency_key"]))
                self.outbox.mark_published(entry["idempotency_key"], str(saved.get("id") if isinstance(saved, dict) else saved))
                published += 1
            except (OSError, ValueError) as exc:
                self.outbox.mark_failed(entry["idempotency_key"], type(exc).__name__)
                failed += 1
        return {"status": "ok", "published": published, "failed": failed}

    def search(self, principal, args):
        domain = str(args.get("domain") or "")
        decision = self.router.check(principal, "read", domain)
        if not decision.allowed:
            return {"status": "denied", "reasons": [decision.reason], "results": []}
        if not self._available():
            return {"status": "unavailable", "message": UNAVAILABLE, "results": []}
        hits = self.client.search(str(args.get("query") or ""), project=PROJECT, limit=int(args.get("limit", 20)))
        return {"status": "ok", "results": [h for h in hits or [] if _domain_of(h) == domain]}

    def get(self, principal, args):
        if not self._available():
            return {"status": "unavailable", "message": UNAVAILABLE}
        observation = self.client.get(args.get("id"))
        domain = _domain_of(observation or {})
        if domain is None or not self.router.check(principal, "read", domain).allowed:
            return {"status": "denied", "reasons": ["not readable"]}
        return {"status": "ok", "observation": observation}

    def status(self, principal):
        return {"store": "available" if self._available() else "unavailable",
                "outbox": self.outbox.status()}
