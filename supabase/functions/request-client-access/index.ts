import { serve } from "https://deno.land/std@0.224.0/http/server.ts";
import { createClient, type SupabaseClient } from "npm:@supabase/supabase-js@2.116.0";
import { verifySignupTurnstile } from "./turnstile.mjs";
import { adultBirthday } from "./signup-age-policy.mjs";

const allowedOrigins = new Set([
  "https://benjaminbenz.com",
  "https://www.benjaminbenz.com",
  "https://gruntr.app",
  "https://www.gruntr.app"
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

async function confirmedMemberId(request: Request, admin: SupabaseClient) {
  const match = request.headers.get("Authorization")?.match(/^Bearer ([^\s]+)$/i);
  if (!match) return null;
  const { data: tokenClaims, error: tokenError } = await admin.auth.getClaims(match[1]);
  if (tokenError || tokenClaims?.claims.role !== "authenticated" || tokenClaims.claims.client_id != null) return null;
  const { data, error: authError } = await admin.auth.getUser(match[1]);
  return !authError && data.user?.email_confirmed_at ? data.user.id : null;
}

async function personalInviteLink(request: Request, admin: SupabaseClient) {
  const memberId = await confirmedMemberId(request, admin);
  if (!memberId) return reply(request, { error: "Sign in to invite a friend." }, 401);
  const { data: code, error } = await admin.rpc("get_gruntr_personal_invite_code", { p_user_id: memberId });
  if (error) return reply(request, { error: "Couldn’t load your invite link. Try again." }, 503);
  if (!code) return reply(request, { error: "An active GRUNTR account is needed to invite a friend." }, 403);
  return reply(request, { code });
}

async function issueMemberInvite(request: Request, admin: SupabaseClient) {
  const memberId = await confirmedMemberId(request, admin);
  if (!memberId) return reply(request, { error: "Sign in to invite a friend." }, 401);

  const token = inviteKey();
  const { data: result, error } = await admin.rpc("issue_gruntr_member_invite", {
    p_id: memberId, p_hash: await digest(token)
  });
  if (result === "ineligible") return reply(request, { error: "An active GRUNTR account is needed to invite a friend." }, 403);
  if (result === "limit") return reply(request, { error: "You’ve made 10 invite links in the last 24 hours. Try again later." }, 429);
  if (result === "member_limit") return reply(request, { error: "All 10 of your referral spots are claimed." }, 409);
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
    return reply(request, { error: "This member’s 10 referral spots are currently claimed.", code: "invite_limit_reached" }, 409);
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
  if (body.action === "get_personal_invite_link") return await personalInviteLink(request, admin);

  // A hidden field lets the form quietly discard simple bot submissions.
  const accepted = () => reply(request, { message: "Request received.", signupAccepted: true });
  if (value(body.website, 100)) return Object.hasOwn(body, "inviteToken")
    ? reply(request, { inviteAccepted: true }) : accepted();

  // Older app builds send only an email. Released apps add a birthday, newer
  // ones send ageConfirmed: true from the "I'm 18 or older" checkbox, and the
  // gruntr.app form also adds a security-check token. None of them send a name.
  const namelessFields = ["email", "ageConfirmed", "dateOfBirth", "turnstileToken", "website", "referralCode"];
  const emailOnlySignup = Object.hasOwn(body, "email") && Object.keys(body).every((key) => namelessFields.includes(key));
  const name = emailOnlySignup ? "GRUNTR Member" : value(body.name, 120);
  const email = value(body.email, 180).toLowerCase();
  const hasBirthday = Object.hasOwn(body, "dateOfBirth") && body.dateOfBirth !== null;
  if (hasBirthday && !adultBirthday(body.dateOfBirth)) {
    return reply(request, { error: "GRUNTR is for adults 18 and older." }, 403);
  }
  const confirmsAdult = Object.hasOwn(body, "ageConfirmed");
  if (confirmsAdult && body.ageConfirmed !== true) {
    return reply(request, { error: "Confirm that you’re 18 or older." }, 403);
  }
  const phone = value(body.phone, 60);
  const goals = value(body.goals, 2000);
  if (name.length < 2 || name.length > 120 || email.length > 180 ||
      !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) || phone.length > 60 || goals.length > 2000) {
    return reply(request, { error: "Add your name and a valid email." }, 400);
  }

  if (Object.hasOwn(body, "inviteToken")) {
    return await redeemMemberInvite(request, admin, value(body.inviteToken, 64), email, name);
  }
  const webOrigin = origin === "https://gruntr.app" || origin === "https://www.gruntr.app";
  // The apps run the same invisible check in a hidden web view. Builds without
  // it send no token, so the app switch stays off until few people use them.
  const appRequest = !origin;
  const sentChallenge = Object.hasOwn(body, "turnstileToken");
  console.log(JSON.stringify({ event: "signup_challenge", source: webOrigin ? "web" : appRequest ? "app" : "other", token: sentChallenge }));
  const requireWebChallenge = webOrigin && Deno.env.get("GRUNTR_TURNSTILE_ENFORCE_WEB") === "true";
  const requireAppChallenge = appRequest && Deno.env.get("GRUNTR_TURNSTILE_ENFORCE_APPS") === "true";
  if ((requireWebChallenge || requireAppChallenge || sentChallenge) &&
      !await verifySignupTurnstile(fetch, Deno.env.get("GRUNTR_TURNSTILE_SECRET"), value(body.turnstileToken, 2048))) {
    return reply(request, { error: "Complete the security check and try again." }, 403);
  }
  const referral = Object.hasOwn(body, "referralCode") ? value(body.referralCode, 32) : null;
  const invalidReferral = () => reply(request, { error: "Invite link is invalid.", code: "invalid_referral_code" }, 400);
  if (referral !== null && !/^[0-9a-f]{32}$/.test(referral)) return invalidReferral();

  const claim = inviteKey();
  const { data: state, error } = await admin.rpc("reserve_gruntr_public_signup", {
    p_email: email, p_name: name, p_phone: phone, p_goals: goals,
    p_claim_hash: await digest(claim), p_referral_code: referral
  });
  const unavailable = () => reply(request, { error: "Couldn’t start account setup. Try again in a few minutes." }, 503);
  if (error) return unavailable();
  if (state === "invalid_referral") return invalidReferral();
  if (state === "invalid") return reply(request, { error: "Add your name and a valid email." }, 400);
  if (state === "check_email") return accepted();
  if (state !== "reserved") return unavailable();

  const { data: invited, error: inviteError } = await admin.auth.admin.inviteUserByEmail(email, {
    redirectTo: "https://benjaminbenz.com/client-invite.html",
    data: { client_name: name, client_email: email, gruntr_public_signup_claim: claim }
  });
  if (inviteError?.code === "email_exists") return accepted();
  if (!inviteError && (hasBirthday || confirmsAdult) && invited?.user) {
    await admin.auth.admin.updateUserById(invited.user.id, {
      app_metadata: { ...invited.user.app_metadata, gruntr_adult_verified_at: new Date().toISOString() }
    });
  }
  return inviteError ? unavailable() : accepted();
});
