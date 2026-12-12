
# KAISA Tier 2 screening in the signed-in portal

The normal resident verification and status routes use the integrated service when the Flutter build is given an approved HTTPS host through `KAISA_IDENTITY_API_URL`. The Community Affairs **Applications** route then opens the screened application queue. These flows authenticate with the user's ordinary Supabase session.

Residents upload or photograph an ID and capture a neutral and a challenge selfie. YuNet and SFace provide the face and head-turn checks. Tesseract reads the ID on the screening server and compares its name and birth date with the private resident profile. OCR produces a category only. Ambiguous dates, partial reads, profile mismatches, and unavailable OCR require review. This does not validate the issuing authority or prove that a document is genuine.

The service keeps the normalized ID in the private `kaisa-screened-identity` bucket and discards selfies and raw text after processing. The status page and reviewer queue receive case references and categorical checks. Supply the approved Community Affairs evidence-check procedure before rollout. Use the case reference to correlate independent in-person or approved records checks. The new UI deliberately sends no ID image, selfie, private image URL, or extracted identity values to the reviewer client.

A submitted case stays pending even if all screening checks pass. An authorized Community Affairs Super Admin must confirm independent evidence review and record the final decision. The database checks the same server-managed Super Admin flag and Community Affairs role as the portal. The older approval RPC continues to handle legacy cases. The database records the reviewer and decision time and grants Tier 2 only after an authorized approval.

## Rollout prerequisites

1. Approve the evidence review procedure, retention period and private-bucket cleanup schedule for real ID images. Confirm the project policy for identity verification and biometric processing.
2. Review and approve `wiring_proposal.sql` as a Supabase migration. Test first against a staging database, including the review role, existing storage configuration and decision notifications.
3. Put the FastAPI service behind an approved HTTPS host with restricted log fields, upload/rate limits, and an upstream timeout suitable for CPU screening. Install Python 3.13, Tesseract with its English language data, and the pinned packages in `requirements.txt`. Run `python -m backend.identity_screening.models` to install checksum-verified model weights. Configure `KAISA_SUPABASE_URL`, `KAISA_SUPABASE_PUBLISHABLE_KEY`, `KAISA_SUPABASE_SERVICE_ROLE_KEY`, and `KAISA_IDENTITY_WEB_ORIGIN` on the server. `KAISA_TESSERACT` can override the executable path. Keep the service-role JWT in the server secret store.
4. Start the service with `python -m uvicorn backend.identity_screening.integrated_api:create_app --factory --no-access-log` behind the HTTPS proxy. Use the hosting platform's required listener address and port. Add only the HTTPS base URL to Flutter through `--dart-define=KAISA_IDENTITY_API_URL=https://your-approved-host`.
5. Sign in with a staging resident and use a fictional ID to verify submission, OCR status and pending review. Sign in separately as a Community Affairs Super Admin to verify independent-review confirmation, final decision, resident status and Tier 2 access. Verify scheduled evidence deletion before processing real IDs.

The local lab has its own entry point and does not require or connect to this integration. Run the synthetic Python tests with `python -m pytest -q backend/identity_screening/tests`. The integrated API test mocks Supabase responses and the OCR subprocess result so it can verify the authorization and status transitions without sending sensitive data to an external system.

## Container build

From the repository root, build the service with:

```sh
docker build -t kaisa-identity-screening -f backend/identity_screening/Dockerfile backend/identity_screening
```

The image packages FastAPI, English Tesseract data, and checksum-verified face models. The Docker ignore file limits the build context to the Python modules and dependency list. Set the Supabase credentials and web origin at runtime through the host's secret settings. The process listens on the host-provided `PORT` or defaults to `8080`.
