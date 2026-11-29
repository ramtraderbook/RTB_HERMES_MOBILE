/// RTB Hermes Mobile hardening policy.
///
/// Single place for the compile-time switches that disable upstream Console
/// surfaces RTB does not allow (spec D-02, D-04, D-12; ADR
/// docs/architecture-decisions/0001-baseline.md, "Console surface hardening"
/// and "minimal patch ledger"). Each upstream entry point checks one of these
/// constants so the fork diff stays small and rebases stay cheap (D-13).
library;

/// Applying `hermes update` from the phone (POST /api/hermes/update).
/// Hermes is updated on the server with the official procedure, never from
/// the app (spec §3.1, §19.3: no automatic upgrades of production).
const bool rtbAllowServerUpdateApply = false;

/// LiteRT / OlliteRT on-device chat (D-02: no local LLM chat; it also probes
/// 127.0.0.1:8000, a production service port on the owner's host).
const bool rtbAllowLocalLiteRt = false;

/// Remote Petdex companion downloads (assets.petdex.dev) — external
/// destination not allowed by default (D-12, §5.2).
const bool rtbAllowPetdexRemote = false;

/// Nous Cloud onboarding and warmup hosts (D-04: never a mandatory path; the
/// owner may re-enable it later by explicit decision).
const bool rtbAllowNousCloud = false;

/// Cleartext network transports are disabled (spec §5.1).
const bool rtbAllowCleartext = false;
