// @ts-types="npm:@types/nodemailer@8.0.2"
import nodemailer from "npm:nodemailer@10.6.3";

const sender = "lustredarlene45@gmail.com";
const queues = [
  {
    claim: "kaisa_claim_certificate_mail",
    recipient: "kaisa_certificate_mail_recipient",
    finish: "kaisa_finish_certificate_mail",
    type: "certificate",
  },
  {
    claim: "kaisa_claim_followed_email_jobs",
    recipient: "kaisa_followed_email_recipient",
    finish: "kaisa_finish_followed_email_job",
    type: "organization",
  },
] as const;

interface Job {
  job_id: string;
  attempt: number;
}

interface Recipient {
  email: string;
  content_title: string;
  organization?: string;
  event_id?: string;
  organization_id?: string;
}

function portalLink(path: string): string | undefined {
  try {
    const url = new URL(Deno.env.get("KAISA_PORTAL_URL") ?? "");
    if (url.protocol === "https:" && !url.username && !url.password) {
      url.hash = path;
      return url.href;
    }
  } catch {
    // The inbox remains available when a public portal URL is not configured.
  }
}

Deno.serve(async (request) => {
  const token = request.headers.get("Authorization")?.slice(7);
  if (
    request.method !== "POST" ||
    !request.headers.get("Authorization")?.startsWith("Bearer ") ||
    !token || !/^[0-9a-f]{64}$/.test(token)
  ) {
    return new Response(null, { status: 401 });
  }
  const project = Deno.env.get("SUPABASE_URL");
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!project || !serviceKey) return new Response(null, { status: 503 });

  async function rpc<T>(name: string, args: object = {}): Promise<T> {
    const result = await fetch(project + "/rest/v1/rpc/" + name, {
      method: "POST",
      headers: {
        apikey: serviceKey!,
        Authorization: "Bearer " + serviceKey,
        "Content-Type": "application/json",
      },
      body: JSON.stringify(args),
      signal: AbortSignal.timeout(7000),
    });
    if (!result.ok) throw new Error(name);
    const body = await result.text();
    return (body ? JSON.parse(body) : null) as T;
  }

  try {
    if (
      !await rpc<boolean>("kaisa_authorize_mail_dispatch", { p_token: token })
    ) {
      return new Response(null, { status: 401 });
    }
    const password = Deno.env.get("KAISA_GMAIL_APP_PASSWORD")?.replace(
      /\s/g,
      "",
    );
    if (!password) {
      return Response.json({
        enabled: false,
        reason: "Gmail credential missing",
      });
    }

    const transport = nodemailer.createTransport({
      host: "smtp.gmail.com",
      port: 465,
      secure: true,
      auth: { user: sender, pass: password },
      connectionTimeout: 7000,
      greetingTimeout: 7000,
      socketTimeout: 10000,
      disableFileAccess: true,
      disableUrlAccess: true,
    });
    // Check the credential before leasing mail, so a configuration problem
    // leaves queued notices available after the credential is replaced.
    try {
      await transport.verify();
    } catch {
      return Response.json({
        error: "Gmail SMTP connection or authentication failed",
      }, { status: 503 });
    }

    const counts = { sent: 0, retry: 0, failed: 0, skipped: 0, unconfirmed: 0 };
    const deadline = Date.now() + 85000;
    for (const queue of queues) {
      if (Date.now() > deadline) break;
      const jobs = await rpc<Job[]>(
        queue.claim,
        queue.type === "organization" ? { p_limit: 2 } : {},
      );
      for (const job of jobs) {
        if (Date.now() > deadline) break;
        const args = { p_job_id: job.job_id, p_attempt: job.attempt };
        let outcome: "sent" | "retry" | "failed" | "skipped" = "skipped";
        let detail: string | null = null;
        try {
          const [recipient] = await rpc<Recipient[]>(queue.recipient, args);
          if (recipient && /^[^\s@,;<>]+@[^\s@,;<>]+$/.test(recipient.email)) {
            const isCertificate = queue.type === "certificate";
            const path = isCertificate
              ? "/resident/profile?tab=certificates"
              : recipient.event_id
              ? "/resident/event-details?event=" +
                encodeURIComponent(recipient.event_id)
              : "/resident/organization-details?organization=" +
                encodeURIComponent(recipient.organization_id ?? "");
            const link = portalLink(path);
            const preferences = portalLink("/resident/settings");
            const text = isCertificate
              ? [
                "A certificate was issued to your KAISA resident profile.",
                recipient.content_title,
                link
                  ? "View the certificate and download your PDF: " + link
                  : "Open KAISA and select Profile, then My Certificates.",
              ]
              : [
                recipient.organization + " published " +
                recipient.content_title + ".",
                link
                  ? "View it in KAISA: " + link
                  : "Open the KAISA resident portal.",
                preferences
                  ? "Manage your email preferences: " + preferences
                  : "Manage email preferences under KAISA Settings.",
              ];
            try {
              await transport.sendMail({
                from: { name: "KAISA", address: sender },
                to: { name: "", address: recipient.email },
                subject: isCertificate
                  ? "Your KAISA eCertificate is ready"
                  : recipient.event_id
                  ? "New KAISA event"
                  : "New KAISA announcement",
                text: text.join("\n\n"),
                messageId: "<" + queue.type + "-" + job.job_id + "@gmail.com>",
              });
              outcome = "sent";
            } catch (error) {
              const smtp = error as { responseCode?: number; command?: string };
              const code = smtp.responseCode;
              if (typeof code === "number") {
                outcome = code >= 400 && code < 500 ? "retry" : "failed";
                detail = "Gmail SMTP " + code;
              } else if (smtp.command === "DATA") {
                outcome = "failed";
                detail = "SMTP delivery unconfirmed after DATA";
              } else {
                outcome = "retry";
                detail = "Temporary SMTP connection failure";
              }
            }
          }
          await rpc(queue.finish, {
            ...args,
            p_result: outcome,
            p_error: detail,
          });
          counts[outcome]++;
        } catch {
          // A leased job can be retried after an interrupted database request.
          counts.unconfirmed++;
        }
      }
    }
    transport.close();
    return Response.json(counts);
  } catch {
    return Response.json({ error: "Mail dispatch unavailable" }, {
      status: 503,
    });
  }
});
