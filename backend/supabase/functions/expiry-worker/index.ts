// Schedule this endpoint through a trusted scheduler using the service-role
// JWT kept in server secrets. Never call it from browser code.
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.49.1";

Deno.serve(async (req) => {
  if (req.method !== "POST") return new Response("Method not allowed", { status: 405 });
  const auth = req.headers.get("authorization") ?? "";
  const token = auth.startsWith("Bearer ") ? auth.slice(7) : "";
  let role = "";
  try { role = JSON.parse(atob(token.split(".")[1])).role ?? ""; } catch { /* invalid token */ }
  if (role !== "service_role") return Response.json({ error: "Service role required" }, { status: 403 });
  const url = Deno.env.get("SUPABASE_URL");
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !serviceKey) return Response.json({ error: "Worker is not configured" }, { status: 503 });
  const db = createClient(url, serviceKey, { auth: { persistSession: false } });
  const { data, error } = await db.rpc("reconcile_expired_subscriptions");
  if (error) return Response.json({ error: "Expiry reconciliation failed" }, { status: 500 });
  return Response.json({ ok: true, notifications_created: data }, { headers: { "Cache-Control": "no-store" } });
});
