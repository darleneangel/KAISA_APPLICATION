# Systems Account Management rollout

The account directory already reads Auth accounts, resident profiles, and approved organization membership roles through `kaisa_systems_account_directory`. The pending migration adds full-email matching for this restricted directory, lifecycle decisions and history, and an Account Management source in `kaisa_systems_security_logs`. The existing directory remains readable before rollout.

The migration bans access through Auth, revokes Auth sessions, and records each lifecycle decision in an append-only private table in the same transaction. Archive retains the Auth user and business relationships. All decision RPCs recheck the Systems role and session on the server. No service-role credentials are needed in Flutter.

The migration changes the PostgREST request hook and adds restrictive policies for authenticated Storage and published RLS tables. Review these changes in a non-production database before deployment. Existing signed Storage URLs, already connected Realtime Broadcast channels, and privileged Edge Function paths need separate end-to-end checks. No migration should be applied until the owner approves these changes and confirms the remaining protected paths enforce lifecycle restrictions.

After approval, verify role denial, stale sessions, last-admin protection, concurrent transitions, Auth sign-in and token refresh, the account directory counts, detail history, and Security & Audit Logs using disposable authorized accounts. Check Dashboard refresh against its data sources separately.
