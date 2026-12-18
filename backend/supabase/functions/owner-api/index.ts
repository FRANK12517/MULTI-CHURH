// Authenticated control-plane API. All authorization and writes are performed
// by PostgreSQL RPCs using the caller's JWT; never put the service role key here.
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.49.1";

const cors = {
  "Access-Control-Allow-Origin": Deno.env.get("APP_ORIGIN") ?? "null",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-request-id",
  "Access-Control-Allow-Methods": "GET, POST, OPTIONS",
  "Vary": "Origin",
};
const reply = (body: unknown, status = 200) => new Response(JSON.stringify(body), {
  status, headers: { ...cors, "Content-Type": "application/json", "Cache-Control": "no-store" },
});

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: cors });
  const origin = req.headers.get("origin");
  if (origin && origin !== Deno.env.get("APP_ORIGIN")) return reply({ error: "Origin not allowed" }, 403);
  if (req.method !== "GET" && req.method !== "POST") return reply({ error: "Method not allowed" }, 405);
  const authorization = req.headers.get("authorization");
  if (!authorization?.startsWith("Bearer ")) return reply({ error: "Authentication required" }, 401);
  const url = Deno.env.get("SUPABASE_URL");
  const anon = Deno.env.get("SUPABASE_ANON_KEY");
  if (!url || !anon) return reply({ error: "Backend is not configured" }, 503);
  const db = createClient(url, anon, { global: { headers: { Authorization: authorization } }, auth: { persistSession: false } });
  const { data: userData, error: authError } = await db.auth.getUser(authorization.slice(7));
  if (authError || !userData.user) return reply({ error: "Invalid session" }, 401);
  const path = new URL(req.url).pathname.split("/").filter(Boolean).at(-1) ?? "";
  try {
    if (req.method === "GET" && path === "registry") {
      const { data, error } = await db.from("tenants").select("id,tenant_code,society_name,denomination,diocese,circuit,town,region,activation,access_lock,lock_reason,provisioning_status,created_at,subscriptions(entitlement,registered_at,trial_started_at,original_trial_ends_at,current_period_starts_at,current_period_ends_at,grace_ends_at)").order("created_at", { ascending: false }).limit(500);
      if (error) throw error;
      return reply({ societies: data });
    }
    if (req.method === "GET" && path === "audit") {
      const { data, error } = await db.from("platform_audit_log").select("id,actor_id,tenant_id,action,reason,details,occurred_at").order("occurred_at", { ascending: false }).limit(200);
      if (error) throw error;
      return reply({ events: data });
    }
    if (req.method === "GET" && path === "payments") {
      const { data, error } = await db.from("platform_payments").select("*").order("created_at", { ascending: false }).limit(500);
      if (error) throw error;
      return reply({ payments: data });
    }
    if (req.method === "GET" && path === "overview") {
      const { data, error } = await db.rpc("owner_platform_overview");
      if (error) throw error;
      return reply({ overview: data });
    }
    if (req.method === "GET" && path === "health") {
      const { data, error } = await db.from("platform_health_checks").select("component,status,detail,checked_at").order("checked_at", { ascending: false }).limit(100);
      if (error) throw error;
      return reply({ checks: data });
    }
    if (req.method === "GET" && path === "migration-status") {
      const { data, error } = await db.from("tenant_migration_runs").select("*").order("started_at", { ascending: false }).limit(200);
      if (error) throw error;
      return reply({ migrations: data });
    }
    if (req.method === "GET" && path === "pricing") {
      const [{ data: current, error: currentError }, { data: history, error: historyError }] = await Promise.all([
        db.from("global_pricing").select("currency,monthly_amount,grace_days,updated_by,updated_at").eq("id", true).single(),
        db.from("platform_price_history").select("currency,monthly_amount,grace_days,changed_by,changed_at").order("changed_at", { ascending: false }).limit(100),
      ]);
      if (currentError) throw currentError;
      if (historyError) throw historyError;
      return reply({ current, history });
    }
    if (req.method === "GET" && path === "notifications") {
      const { data, error } = await db.from("platform_notifications").select("id,tenant_id,kind,message,read_at,created_at").order("created_at", { ascending: false }).limit(500);
      if (error) throw error;
      return reply({ notifications: data });
    }
    if (req.method === "GET" && path === "support-grants") {
      const { data, error } = await db.from("support_grants").select("id,tenant_id,owner_id,reason,mode,starts_at,expires_at,revoked_at").order("starts_at", { ascending: false }).limit(200);
      if (error) throw error;
      return reply({ grants: data });
    }
    if (req.method === "POST") {
      const input = await req.json();
      if (!input || typeof input !== "object") return reply({ error: "Invalid request" }, 400);
      let rpc: string;
      let args: Record<string, unknown>;
      switch (input.action) {
        case "provision":
          rpc = "provision_tenant";
          args = { p_code: input.code, p_society: input.society, p_diocese: input.diocese, p_circuit: input.circuit ?? null, p_town: input.town ?? null, p_region: input.region ?? null, p_idempotency_key: input.idempotencyKey };
          break;
        case "access":
          rpc = "owner_set_access";
          args = { p_tenant: input.tenantId, p_activation: input.activation, p_lock: input.lock, p_reason: input.reason };
          break;
        case "extend":
          rpc = "owner_extend_subscription";
          args = { p_tenant: input.tenantId, p_new_expiry: input.expiresAt, p_reason: input.reason, p_idempotency_key: input.idempotencyKey };
          break;
        case "pricing":
          rpc = "owner_update_pricing";
          args = { p_currency: input.currency, p_monthly_amount: input.monthlyAmount, p_grace_days: input.graceDays };
          break;
        case "payment-review":
          rpc = "owner_verify_payment";
          args = { p_payment: input.paymentId, p_approve: input.approve === true, p_reason: input.reason, p_idempotency_key: input.idempotencyKey };
          break;
        case "notification-read":
          rpc = "mark_platform_notification_read";
          args = { p_notification: input.notificationId };
          break;
        case "support-grant":
          rpc = "owner_create_support_grant";
          args = { p_tenant: input.tenantId, p_reason: input.reason, p_mode: input.mode, p_minutes: input.minutes };
          break;
        case "payment-submit":
          rpc = "tenant_submit_payment";
          args = { p_tenant: input.tenantId, p_amount: input.amount, p_currency: input.currency, p_reference: input.reference, p_months: input.months };
          break;
        default:
          return reply({ error: "Unsupported action" }, 400);
      }
      const { data, error } = await db.rpc(rpc, args);
      if (error) throw error;
      return reply({ ok: true, result: data });
    }
    return reply({ error: "Not found" }, 404);
  } catch (e) {
    const message = e instanceof Error ? e.message : "Request failed";
    const forbidden = /authorization required|permission denied/i.test(message);
    return reply({ error: forbidden ? "System Owner authorization required" : message }, forbidden ? 403 : 400);
  }
});
