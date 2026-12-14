
# Proposed Supabase schema for screened verification

This is a proposal. The local lab has no Supabase connection. No migrations, live changes, or image transfers are part of this phase. The current manually reviewed `kaisa_identity_requests` and Tier 2 administrative authorization remain independent.

| Relation (private schema preferred) | Fields and constraints |
| --- | --- |
| `identity_applications` | UUID primary key, resident FK to `auth.users`, supported `id_type`, lifecycle status, versioned privacy notice acknowledgment and time, created and updated times, evidence expiration. One active attempt per resident if policy requires it. |
| `identity_screening_runs` | UUID primary key, application FK, ordered attempt number with application-scoped uniqueness, versioned engine and threshold configuration, fixed four-value outcome, categorical check results and reason codes, completion time. No images, raw biometrics, similarity scores, or model vectors. |
| `identity_evidence` | Application FK, evidence category, random private object locator, MIME type, byte size, upload time, expiry, and deletion status. One object per category per accepted attempt. Keep this table out of the Data API and omit all locators from client projections. |
| `identity_review_assignments` | Application FK, reviewer FK, approved role scope, assignment and revocation times. Index active assignments by reviewer. |
| `identity_admin_decisions` | UUID primary key, application FK, reviewer FK, controlled reason code, action and time, policy version. Keep decision history append-only. Final Tier 2 authorization uses the approved administrative path after review. |
| `identity_audit_events` | UUID primary key, application FK, actor reference and role, action, result, correlation ID and time. Use fixed event codes without names, document numbers, object URLs, raw image bytes, or request payloads. |

Enable RLS and explicit least-privilege grants on all exposed relations. Give residents only a safe projection of their own cases. Scope reviewer access through server-managed role assignment and case assignment, with audit entries for privileged access and decisions. Never rely on editable user metadata. Restrict create and transition operations to authorized endpoints, and transact a decision with its audit event. The screening principal receives only the privileges required to process an eligible case and record its outcome. It has no entitlement-write privilege. Index resident case history, reviewer queue filters, and the evidence purge schedule. [Supabase RLS](https://supabase.com/docs/guides/database/postgres/row-level-security)

Use a dedicated private bucket. An approved worker can upload, read, and delete objects with narrowly scoped credentials. Keep government IDs, selfies, signed URLs, and object locators away from client responses. If policy requires independent manual evidence checks, approve a separate controlled process and explicitly resolve how it may handle those materials before enabling any storage. Reuse the existing official identity verification process where applicable. [Supabase storage access control](https://supabase.com/docs/guides/storage/security/access-control)

Approve a collection purpose, evidence retention deadline, and longer case/audit retention rules before a real pilot. Schedule a worker to remove expired objects through the Storage API and mark the deletion complete only after confirmation. Use retryable object deletion, protected backups and documented expiration there, and an explicitly approved and recorded hold process. Store credentials only on the server, restrict log fields and access, and review this design with privacy and Community Affairs stakeholders before preparing a migration.
