import { serve } from "https://deno.land/std@0.224.0/http/server.ts";
import { createClient, type SupabaseClient } from "npm:@supabase/supabase-js@2.116.0";

const allowedOrigins = new Set([
  "https://benjaminbenz.com",
  "https://www.benjaminbenz.com"
]);

function headers(request: Request) {
  const origin = request.headers.get("Origin");
  return {
    "Access-Control-Allow-Origin": origin && allowedOrigins.has(origin) ? origin : "https://benjaminbenz.com",
    "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Cache-Control": "no-store",
    "Content-Type": "application/json",
    "Vary": "Origin"
  };
}

function reply(request: Request, body: Record<string, unknown>, status = 200) {
  return new Response(JSON.stringify(body), { status, headers: headers(request) });
}

function value(input: unknown, limit: number) {
  return typeof input === "string" ? input.trim().slice(0, limit + 1) : "";
}

const inviteKeyPattern = /^[0-9a-f]{64}$/;

function inviteKey() {
  return Array.from(crypto.getRandomValues(new Uint8Array(32)), (byte) => byte.toString(16).padStart(2, "0")).join("");
}

async function digest(key: string) {
  const hash = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(key));
  return Array.from(new Uint8Array(hash), (byte) => byte.toString(16).padStart(2, "0")).join("");
}

async function issueMemberInvite(request: Request, admin: SupabaseClient) {
  const match = request.headers.get("Authorization")?.match(/^Bearer ([^\s]+)$/i);
  if (!match) return reply(request, { error: "Sign in to invite a friend." }, 401);
  const { data: tokenClaims, error: tokenError } = await admin.auth.getClaims(match[1]);
  if (tokenError || tokenClaims?.claims.role !== "authenticated" || tokenClaims.claims.client_id != null) {
    return reply(request, { error: "Sign in to invite a friend." }, 401);
  }
  const { data, error: authError } = await admin.auth.getUser(match[1]);
  if (authError || !data.user?.email_confirmed_at) {
    return reply(request, { error: "Sign in to invite a friend." }, 401);
  }

  const token = inviteKey();
  const { data: result, error } = await admin.rpc("issue_gruntr_member_invite", {
    p_id: data.user.id, p_hash: await digest(token)
  });
  if (result === "ineligible") return reply(request, { error: "An active GRUNTR account is needed to invite a friend." }, 403);
  if (result === "limit") return reply(request, { error: "You’ve made five invite links in the last 24 hours. Try again later." }, 429);
  if (result === "member_limit") return reply(request, { error: "All five of your invite spots are claimed." }, 409);
  if (error || result !== "issued") return reply(request, { error: "Couldn’t create an invite. Try again." }, 503);

  return reply(request, { inviteUrl: `https://benjaminbenz.com/client-access-request.html#invite=${token}` });
}

async function redeemMemberInvite(
  request: Request, admin: SupabaseClient, token: string, email: string, name: string
) {
  const invalid = () => reply(request, { error: "This invite has expired or has already been used. Ask your friend for a new link." }, 410);
  if (!inviteKeyPattern.test(token)) return invalid();
  const claim = inviteKey();
  const args = { p_hash: await digest(token), p_email: email, p_claim: await digest(claim) };
  const { data: state, error } = await admin.rpc("reserve_gruntr_member_invite", args);
  const unavailable = () => reply(request, { error: "Couldn’t complete the invite. Try again in a few minutes." }, 503);
  const sent = () => reply(request, { inviteAccepted: true });
  if (error) return unavailable();
  if (state === "invalid") return invalid();
  if (state === "sent") return sent();
  if (state === "member_limit") {
    return reply(request, { error: "This member’s five invite spots are currently claimed.", code: "invite_limit_reached" }, 409);
  }
  if (state === "existing") return reply(request, { error: "This email already has an account or setup link. Sign in or request a fresh setup link." }, 409);
  if (state === "pending") return reply(request, { error: "This invite is being processed. Check your email or try again in a few minutes." }, 409);
  if (state !== "reserved") return unavailable();

  const { error: inviteError } = await admin.auth.admin.inviteUserByEmail(email, {
    redirectTo: "https://benjaminbenz.com/client-invite.html",
    data: { client_name: name, client_email: email, gruntr_member_claim: claim }
  });
  if (inviteError) return unavailable();
  const { data: completed } = await admin.rpc("reserve_gruntr_member_invite", args);
  return completed === "sent" ? sent() : unavailable();
}

async function sendTrainerSignup(request: Request, admin: SupabaseClient, body: Record<string, unknown>) {
  const token = value(body.inviteToken, 75);
  const email = value(body.email, 254).toLowerCase();
  const name = value(body.name, 100);
  if (!/^gr_trainer_[0-9a-f]{64}$/.test(token) || email.length > 254 ||
      !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) || !name || name.length > 100 || /[\u0000-\u001f\u007f]/.test(name)) {
    return reply(request, { error: "Enter your name and the email address your trainer invited." }, 400);
  }

  const { data: state, error } = await admin.rpc("reserve_gruntr_trainer_signup", { p_token: token, p_email: email });
  if (state === "unavailable") {
    return reply(request, { error: "This invitation is unavailable for that email. Ask your trainer for a new link." }, 410);
  }
  if (state === "sign_in") return reply(request, { status: "sign_in" });
  if (state === "wait") return reply(request, { error: "Check your inbox or wait two minutes before requesting another link." }, 429);
  const unavailable = () => reply(request, { error: "Couldn’t send your signup link. Try again in a few minutes." }, 503);
  if (error || state !== "send") return unavailable();

  const { error: mailError } = await admin.auth.admin.inviteUserByEmail(email, {
    redirectTo: "https://benjaminbenz.com/trainer-invite.html",
    // This resumes the interface on another device. The acceptance RPC validates
    // the invitation again against the authenticated recipient.
    data: { full_name: name, gruntr_trainer_invite: token }
  });
  return mailError ? unavailable() : reply(request, { status: "sent" });
}

serve(async (request) => {
  const origin = request.headers.get("Origin");
  if (origin && !allowedOrigins.has(origin)) return reply(request, { error: "Origin is not allowed." }, 403);
  if (request.method === "OPTIONS") return new Response("ok", { headers: headers(request) });
  if (request.method !== "POST") return reply(request, { error: "Use POST." }, 405);

  const rawBody = await request.text();
  if (rawBody.length > 5000) return reply(request, { error: "Request is too large." }, 413);
  let body: Record<string, unknown>;
  try {
    const parsed = JSON.parse(rawBody);
    if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) throw new Error("Invalid request");
    body = parsed;
  } catch {
    return reply(request, { error: "Invalid request." }, 400);
  }

  const url = Deno.env.get("SUPABASE_URL");
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !serviceKey) return reply(request, { error: "Sign-up is temporarily unavailable." }, 503);

  const admin = createClient(url, serviceKey, { auth: { persistSession: false } });
  if (body.action === "issue_member_invite") return await issueMemberInvite(request, admin);
  if (body.action === "send_trainer_signup") return await sendTrainerSignup(request, admin, body);

  // A hidden field lets the form quietly discard simple bot submissions.
  if (value(body.website, 100)) return reply(request, { message: "Request received." });

  const name = value(body.name, 120);
  const email = value(body.email, 180).toLowerCase();
  const phone = value(body.phone, 60);
  const goals = value(body.goals, 2000);
  if (name.length < 2 || name.length > 120 || email.length > 180 ||
      !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) || phone.length > 60 || goals.length > 2000) {
    return reply(request, { error: "Add your name and a valid email." }, 400);
  }

  if (Object.hasOwn(body, "inviteToken")) {
    return await redeemMemberInvite(request, admin, value(body.inviteToken, 64), email, name);
  }
  const { error } = await admin.from("client_access_requests").insert({ name, email, phone, goals });
  if (error && error.code !== "23505") {
    return reply(request, { error: "Could not submit your request. Please try again." }, 503);
  }
  return reply(request, { message: "Request received." });
});
