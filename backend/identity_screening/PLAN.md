# Phase 1 implementation plan

1. Preserve the current Supabase manual verification and authorization flows. Add a loopback-only prototype with separate local resident and reviewer credentials.
2. Validate bounded image inputs, detect and align portraits with YuNet, compare them using SFace, and evaluate a separate randomized selfie challenge. Store only outcome categories and operational case metadata.
3. Verify the API with synthetic fixtures and exercise the actual pretrained model on a fictional portrait.
4. Add the selfie step to the opt-in local resident verification flow while retaining upload and ID camera capture. Run the same resident routes and the Community Affairs queue in a standalone Flutter lab without Supabase.
5. Propose the production Supabase contracts and review gates. Applying a migration and deploying require separate approval.
