import { createClient } from "https://esm.sh/@supabase/supabase-js@2.49.1";

Deno.serve(async (req) => {
  const headers = { "Content-Type": "application/json", "Cache-Control": "no-store", "Vary": "Origin" };
  const origin = req.headers.get("origin");
  const allowed = Deno.env.get("APP_ORIGIN");
  if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: { ...headers, "Access-Control-Allow-Origin": allowed ?? "null", "Access-Control-Allow-Headers": "authorization, apikey, content-type", "Access-Control-Allow-Methods": "POST, OPTIONS" } });
  const send = (data: unknown, status = 200) => new Response(JSON.stringify(data), { status, headers: { ...headers, "Access-Control-Allow-Origin": allowed ?? "null" } });
  if (origin && origin !== allowed) return send({ error: "Origin not allowed" }, 403);
  if (req.method !== "POST") return send({ error: "Method not allowed" }, 405);
  const auth = req.headers.get("authorization");
  if (!auth?.startsWith("Bearer ")) return send({ error: "Authentication required" }, 401);
  try {
    const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_ANON_KEY")!, { global: { headers: { Authorization: auth } }, auth: { persistSession: false } });
    const { data: user, error: ue } = await db.auth.getUser(auth.slice(7));
    if (ue || !user.user) return send({ error: "Invalid session" }, 401);
    const { tenantId } = await req.json();
    if (typeof tenantId !== "string") return send({ error: "Tenant ID required" }, 400);
    const { data, error } = await db.rpc("current_tenant_entitlement", { p_tenant: tenantId });
    if (error) return send({ error: /membership required/i.test(error.message) ? "Tenant membership required" : error.message }, 403);
    const entitlement = Array.isArray(data) ? data[0] : data;
    if (!entitlement) return send({ error: "Tenant not found" }, 404);
    return send({ ...entitlement, userId: user.user.id }, entitlement.allowed ? 200 : 423);
  } catch {
    return send({ error: "Invalid entitlement request" }, 400);
  }
});
