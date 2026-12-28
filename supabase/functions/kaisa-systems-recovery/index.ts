import { createClient } from "npm:@supabase/supabase-js@2";

const headers = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Content-Type": "application/json",
};

Deno.serve(async (request) => {
  if (request.method === "OPTIONS") return new Response(null, { headers });
  const reply = (status: number) =>
    Response.json({ sent: status === 200 }, { status, headers });
  if (request.method !== "POST") return reply(405);
  const authorization = request.headers.get("Authorization");
  if (!authorization?.startsWith("Bearer ")) return reply(401);
  try {
    const client = createClient(
      Deno.env.get("SUPABASE_URL")!,
      Deno.env.get("SUPABASE_ANON_KEY")!,
      {
        global: { headers: { Authorization: authorization } },
        auth: { persistSession: false, autoRefreshToken: false },
      },
    );
    const { data: { user }, error: invalid } = await client.auth.getUser(authorization.slice(7));
    if (invalid || !user) return reply(401);
    // This RPC validates the live session, account state and Systems role.
    const { data: settings, error: denied } = await client.rpc("kaisa_systems_settings_overview");
    if (denied || settings?.user_id !== user.id) return reply(403);
    const body = await request.json();
    const email = typeof body?.email === "string" ? body.email.trim() : "";
    if (!email || email.length > 254 || !/^[^\s@]+@[^\s@]+$/.test(email)) return reply(400);
    const { error } = await client.auth.resetPasswordForEmail(email);
    return reply(error ? 502 : 200);
  } catch {
    return reply(400);
  }
});
