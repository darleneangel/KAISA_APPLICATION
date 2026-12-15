# Operations reporting backend proposal

## Export history

Operations currently generates PDF and CSV files on the device. The available organization export audit is scoped to organization administrators and does not record these LGU exports.

Add an append-only export metadata relation in `kaisa_monitoring_private` with a read RPC for paginated history and a write RPC for completed Operations exports. Derive the administrator ID and timestamp server-side. Record the report type, title, date range, organization and category filters, format, and record count. Use the Operations role guard for both RPCs. Support search by title or administrator and filters for type and date range. Record generation history independently of events and other operational records.

Metadata alone would support history rows. Historical downloads would require a separate decision about private file storage, retention, and who may retrieve the original snapshot. A client download cannot confirm that the user kept the file.

## Confidential evidence

`public.kaisa_event_private_reports` currently has no attachment metadata. If evidence is required, associate attachment metadata with each report in a protected relation and expose authorized attachment metadata through a case-specific Operations detail RPC. Use private storage policies and short-lived access for attachment views. Preserve reporter anonymity and existing case review history. Decide upload limits and retention before adding an upload workflow.

Both changes require separate review and migration approval.
