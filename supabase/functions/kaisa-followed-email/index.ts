interface Job {
  job_id: string;
  attempt: number;
}

interface Recipient {
  email: string;
  content_title: string;
  organization: string;
  event_id: string | null;
  organization_id: string;
}

type Outcome = "sent" | "skipped" | "failed" | "retry";

Deno.serve(async (request) => {
  const dispatchToken = Deno.env.get("KAISA_EMAIL_DISPATCH_TOKEN");
  if (
    request.method !== "POST" || !dispatchToken ||
    request.headers.get("Authorization") !== "Bearer " + dispatchToken
  ) {
    return new Response(null, { status: 401 });
  }
  if (Deno.env.get("KAISA_EMAIL_ENABLED") !== "true") {
    return Response.json({ enabled: false });
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  const resendKey = Deno.env.get("RESEND_API_KEY");
  const from = Deno.env.get("KAISA_EMAIL_FROM");
  const portal = Deno.env.get("KAISA_PORTAL_URL");
  if (!supabaseUrl || !serviceKey || !resendKey || !from || !portal) {
    return Response.json({ error: "Email worker is unconfigured" }, {
      status: 503,
    });
  }

  const portalUrl = new URL(portal);
  if (
    portalUrl.protocol !== "https:" || portalUrl.username || portalUrl.password
  ) {
    return Response.json({ error: "Invalid portal URL" }, { status: 503 });
  }

  async function rpc<T>(name: string, args: object): Promise<T> {
    const response = await fetch(supabaseUrl + "/rest/v1/rpc/" + name, {
      method: "POST",
      headers: {
        apikey: serviceKey!,
        Authorization: "Bearer " + serviceKey,
        "Content-Type": "application/json",
      },
      body: JSON.stringify(args),
      signal: AbortSignal.timeout(8000),
    });
    if (!response.ok) throw new Error(name);
    const body = await response.text();
    return (body ? JSON.parse(body) : null) as T;
  }

  try {
    const jobs = await rpc<Job[]>("kaisa_claim_followed_email_jobs", {
      p_limit: 5,
    });
    const counts = { sent: 0, skipped: 0, failed: 0, retry: 0, unconfirmed: 0 };
    for (const job of jobs) {
      const args = { p_job_id: job.job_id, p_attempt: job.attempt };
      try {
        const [recipient] = await rpc<Recipient[]>(
          "kaisa_followed_email_recipient",
          args,
        );
        let result: Outcome = "skipped";
        let error: string | null = null;

        if (recipient) {
          try {
            const page = recipient.event_id
              ? "/resident/event-details?event=" +
                encodeURIComponent(recipient.event_id)
              : "/resident/organization-details?organization=" +
                encodeURIComponent(recipient.organization_id);
            const url = new URL("#" + page, portalUrl);
            const settings = new URL("#/resident/settings", portalUrl);
            const response = await fetch("https://api.resend.com/emails", {
              method: "POST",
              headers: {
                Authorization: "Bearer " + resendKey,
                "Content-Type": "application/json",
                "Idempotency-Key": "kaisa/followed/" + job.job_id,
              },
              body: JSON.stringify({
                from,
                to: [recipient.email],
                subject: recipient.event_id
                  ? "New KAISA event"
                  : "New KAISA announcement",
                text: [
                  recipient.organization + " published " +
                  recipient.content_title + ".",
                  "View it in KAISA: " + url.href,
                  "Manage your email preferences: " + settings.href,
                ].join("\n\n"),
              }),
              signal: AbortSignal.timeout(8000),
            });
            if (response.ok) {
              result = "sent";
            } else {
              error = "Provider HTTP " + response.status;
              result =
                [409, 429].includes(response.status) || response.status >= 500
                  ? "retry"
                  : "failed";
            }
            await response.body?.cancel();
          } catch {
            result = "retry";
            error = "Provider request interrupted";
          }
        }

        await rpc("kaisa_finish_followed_email_job", {
          ...args,
          p_result: result,
          p_error: error,
        });
        counts[result]++;
      } catch {
        // The lease expires so another invocation can retry with the same key.
        counts.unconfirmed++;
      }
    }
    return Response.json(counts);
  } catch {
    return Response.json({ error: "Unable to claim delivery jobs" }, {
      status: 503,
    });
  }
});
