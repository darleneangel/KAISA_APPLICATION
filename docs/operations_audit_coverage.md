# Operations audit coverage

The Operations Audit Logs route reads persisted announcement revisions and confidential event moderation history. Both existing RPCs enforce the Operations role. The screen periodically reconciles while visible and refreshes when the app resumes because the private history tables are outside the Realtime publication.

The proposed audit feed migration adds a guarded, read-only RPC. It combines the existing ledgers, joins authenticated account names and emails on the server, and can include persisted Supabase Auth login and logout events for currently assigned Operations administrators. Live inspection found no persisted login or logout rows in the inspected Auth ledger. The feed does not expose the Auth payload, reporter identity, credentials, network addresses, or full announcement snapshots.

| Workflow | Verified source or remaining gap |
| --- | --- |
| Authentication | The proposed projection reads provider-stored login and logout events when available. Confirm Auth audit persistence and retention before relying on these records. |
| Organization Monitoring | The current Operations screen reads organization information. There is no Operations record-access ledger. Registry or organization staff audit trails belong to their respective scopes. |
| Event Management | Existing case review transitions and reasons are persisted. Event monitoring reads and local exports are not case-review events. No separate Operations event-edit history was found. |
| Participation Monitoring | Local PDF and CSV delivery has no Operations export audit record. |
| Official Announcements | Draft creation, editing, publishing, and archival use the existing announcement history ledger. |
| Reports & Analytics | Files are generated locally without a persisted Operations export ledger. See the reporting backend proposal for tracked generation and retention. |
| Settings | Operations preferences are local and have no server-side revision history. |
| Account Settings | There is no dedicated Operations account-change audit feed. Future coverage should use allowlisted account action types and server-derived actors, without storing credential values. |

The pending migration creates no audit events and changes no existing table policy or publication. Remaining workflow gaps need event producers at the authorized operation boundary, with idempotency for retries and separate review of event retention. Existing historical gaps cannot be reconstructed reliably.
