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
  {
    claim: "kaisa_claim_staff_invitation_mail",
    recipient: "kaisa_staff_invitation_mail_recipient",
    finish: "kaisa_finish_staff_invitation_mail",
    type: "staff_invitation",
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
  invitation_id?: string;
}

function portalLink(
  path: string,
  setting = "KAISA_PORTAL_URL",
): string | undefined {
  try {
    const url = new URL(Deno.env.get(setting) ?? "");
    if (url.protocol === "https:" && !url.username && !url.password) {
      url.hash = path;
      return url.href;
    }
  } catch {
    // The inbox remains available when a public portal URL is not configured.
  }
}

function escapeHtml(value: string): string {
  const entities: Record<string, string> = {
    "&": "&amp;",
    "<": "&lt;",
    ">": "&gt;",
    '"': "&quot;",
    "'": "&#39;",
  };
  return value.replace(/[&<>"']/g, (character) => entities[character]);
}

function invitationEmail(recipient: Recipient, link?: string) {
  const announcement =
    `${recipient.organization} invited you to serve as ${recipient.content_title}.`;
  const review =
    "Sign in to KAISA with your resident account, then open Profile → Staff Invitations to review and respond.";
  const button = link
    ? `<p style="margin:24px 0"><a href="${
      escapeHtml(link)
    }" style="display:inline-block;padding:12px 20px;border-radius:24px;background:#00492c;color:#ffffff;text-decoration:none;font-weight:bold">View invitation</a></p>`
    : "";
  return {
    subject: "You’ve been invited to join organization staff on KAISA",
    text: [announcement, review, ...(link ? ["View invitation: " + link] : [])]
      .join("\n\n"),
    html:
      `<!doctype html><html lang="en"><body style="margin:0;background:#f9f9ff;color:#151c27;font-family:Arial,sans-serif">
      <div style="max-width:540px;margin:24px auto;padding:28px;background:white;border:1px solid #d3daea;border-radius:12px">
        <p style="color:#00492c;font-weight:bold;letter-spacing:1px">KAISA</p>
        <h1 style="font-size:24px">Organization staff invitation</h1>
        <p>${escapeHtml(announcement)}</p>
        <p>${escapeHtml(review)}</p>
        ${button}
      </div>
    </body></html>`,
  };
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
    } catch (error) {
      const smtp = error as { code?: string; responseCode?: number };
      const reason = smtp.code === "EAUTH" || smtp.responseCode === 535
        ? "smtp_authentication"
        : smtp.code === "ETIMEDOUT" || smtp.code === "ECONNECTION" ||
            smtp.code === "ECONNREFUSED" || smtp.code === "EDNS"
        ? "smtp_connection"
        : "smtp_verification";
      return Response.json({
        error: "Gmail SMTP connection or authentication failed",
        reason,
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
            const isStaffInvitation = queue.type === "staff_invitation";
            const path = isCertificate
              ? "/resident/profile?tab=certificates"
              : isStaffInvitation
              ? "/resident/staff-invitations?invitation=" +
                encodeURIComponent(recipient.invitation_id ?? "")
              : recipient.event_id
              ? "/resident/event-details?event=" +
                encodeURIComponent(recipient.event_id)
              : "/resident/organization-details?organization=" +
                encodeURIComponent(recipient.organization_id ?? "");
            const link = portalLink(path);
            const staffEmail = isStaffInvitation
              ? invitationEmail(
                recipient,
                portalLink(path, "KAISA_STAFF_INVITATION_PORTAL_URL"),
              )
              : undefined;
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
                subject: staffEmail?.subject ??
                  (isCertificate
                    ? "Your KAISA eCertificate is ready"
                    : recipient.event_id
                    ? "New KAISA event"
                    : "New KAISA announcement"),
                text: staffEmail?.text ?? text.join("\n\n"),
                html: staffEmail?.html,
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
