"""BridgeService: the four bridge operations over ACL, filter, outbox and Engram RTB.

The principal (profile) is always supplied by the caller from the trusted
Hermes registration context; tool arguments can never change it.
"""
import hashlib
import json
import sqlite3
import time

try:  # package import (Hermes)
    from . import publication_filter
    from .engram_client import StoreIdentityError
    from .outbox import ItemTooLarge, OutboxFull
except ImportError:  # plugin directory on sys.path (unit tests)
    import publication_filter
    from engram_client import StoreIdentityError
    from outbox import ItemTooLarge, OutboxFull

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
        source = args.get("source")
        if source is not None:
            source = str(source)
            source_check = publication_filter.check("", source, max_bytes=256)
            reasons = [reason for reason in source_check.reasons if reason not in ("Empty content", "Trivial content")]
            if reasons:
                return {"status": "rejected", "reasons": reasons}
        provenance = {
            "profile": principal,
            "domain": domain,
            "session_id": kwargs.get("session_id"),
            "conversation_id": kwargs.get("conversation_id"),
            "task_id": kwargs.get("task_id"),
            "claimed_source": source,
            "time": self.clock(),
        }
        key = _key(principal, domain, title, content)
        try:
            self.outbox.enqueue(key, principal, domain, title, content, provenance, review=decision.review)
        except ItemTooLarge:
            return {"status": "rejected", "reasons": ["too large"]}
        except OutboxFull:
            return {"status": "rejected", "reasons": ["outbox full"]}
        except sqlite3.OperationalError:
            return {"status": "rejected", "reasons": ["outbox unavailable"]}
        return {"status": "review" if decision.review else "queued", "reasons": []}

    def _available(self):
        try:
            self.client.ensure_store_identity(self.config.store_id)
        except (StoreIdentityError, OSError, ValueError):
            return False
        # Queue and lifecycle state belong to the store they were made for.
        return self.outbox.bind_store(self.config.store_id)

    def deliver_pending(self, now=None):
        if not self._available():
            return {"status": "unavailable", "message": UNAVAILABLE, "published": 0, "failed": 0}
        published = failed = 0
        for entry in self.outbox.pending(self.clock() if now is None else now):
            # Re-authorize against the CURRENT policy: an item queued during an
            # outage must not be published after the owner revoked the profile
            # or switched it to review.
            decision = self.router.check(entry["profile"], "publish", entry["domain"])
            if not decision.allowed:
                self.outbox.mark_state(entry["idempotency_key"], "blocked", "not authorized")
                continue
            if decision.review:
                self.outbox.mark_state(entry["idempotency_key"], "review", None)
                continue
            p = entry["provenance"]
            provenance = {"profile": p.get("profile"), "domain": p.get("domain"),
                          "session": p.get("session_id"), "conversation": p.get("conversation_id"),
                          "claimed_source": p.get("claimed_source")}
            footer = "\n\n---\nrtb-provenance: " + json.dumps(provenance, separators=(",", ":"))
            content = entry["content"] + footer
            identity = json.dumps(["rtb-publication-v1", entry["idempotency_key"], content],
                                  ensure_ascii=True, separators=(",", ":"))
            operation_id = hashlib.sha256(identity.encode("utf-8")).hexdigest()
            try:
                saved = self.client.save(entry["title"], content, project=PROJECT,
                                         type="discovery", topic_key=_topic(entry["domain"], entry["idempotency_key"]),
                                         operation_id=operation_id, previous_operation_id=entry["idempotency_key"])
                self.outbox.mark_published(entry["idempotency_key"], str(saved.get("id") if isinstance(saved, dict) else saved))
                published += 1
            except (OSError, ValueError) as exc:
                self.outbox.mark_failed(entry["idempotency_key"], type(exc).__name__, str(exc))
                failed += 1
        return {"status": "ok", "published": published, "failed": failed}

    def search(self, principal, args):
        domain = str(args.get("domain") or "")
        decision = self.router.check(principal, "read", domain)
        if not decision.allowed:
            return {"status": "denied", "reasons": [decision.reason], "results": []}
        if not self._available():
            return {"status": "unavailable", "message": UNAVAILABLE, "results": []}
        try:
            self.deliver_pending()
        except Exception:
            pass
        hits = self.client.search(str(args.get("query") or ""), project=PROJECT, limit=int(args.get("limit", 20)))
        hits = [h for h in hits or [] if _domain_of(h) == domain]
        return {"status": "ok", "results": self._apply_lifecycle(hits)}

    def _apply_lifecycle(self, hits):
        """Owner decisions apply to every reader: archived and
        deletion-requested observations are hidden; disputed and corrected ones
        carry their state."""
        ids = [h.get("id") for h in hits if isinstance(h.get("id"), int)]
        states = self.outbox.lifecycle(ids)
        out = []
        for h in hits:
            state = states.get(h.get("id"))
            if state in ("archived", "deletion_requested"):
                continue
            out.append({**h, "lifecycle": state} if state else h)
        return out

    def get(self, principal, args):
        value = args.get("id")
        if isinstance(value, bool) or not (isinstance(value, int) or isinstance(value, str) and value.isascii() and value.isdigit()):
            return {"status": "denied", "reasons": ["invalid id"]}
        try:
            value = int(value)
        except ValueError:
            return {"status": "denied", "reasons": ["invalid id"]}
        if value <= 0:
            return {"status": "denied", "reasons": ["invalid id"]}
        if not self._available():
            return {"status": "unavailable", "message": UNAVAILABLE}
        try:
            observation = self.client.get(value)
        except (OSError, ValueError):
            observation = None  # missing and forbidden look the same
        domain = _domain_of(observation or {})
        if domain is None or not self.router.check(principal, "read", domain).allowed:
            return {"status": "denied", "reasons": ["not readable"]}
        visible = self._apply_lifecycle([observation])
        if not visible:
            return {"status": "denied", "reasons": ["not readable"]}
        return {"status": "ok", "observation": visible[0]}

    def status(self, principal):
        available = self._available()
        if available:
            try:
                self.deliver_pending()
            except Exception:
                pass
        # A bot sees only its own queue; global counts are for the owner.
        return {"store": "available" if available else "unavailable",
                "outbox": self.outbox.status(principal),
                "failure_history": self.outbox.failure_history(principal)}
