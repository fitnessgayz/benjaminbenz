import { serve } from "https://deno.land/std@0.224.0/http/server.ts";
import { createClient } from "jsr:@supabase/supabase-js@2";

const allowedOrigins = new Set([
  "https://benjaminbenz.com",
  "https://gruntr.app",
  "https://www.benjaminbenz.com",
  "http://127.0.0.1:4177",
  "http://localhost:4177",
  "http://127.0.0.1:4191",
  "http://localhost:4191",
  "http://127.0.0.1:4196",
  "http://localhost:4196"
]);

function corsHeaders(request: Request) {
  const origin = request.headers.get("Origin") || "https://benjaminbenz.com";
  const allowedOrigin = allowedOrigins.has(origin) ? origin : "https://benjaminbenz.com";

  return {
    "Access-Control-Allow-Origin": allowedOrigin,
    "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Vary": "Origin"
  };
}

function jsonResponse(request: Request, body: Record<string, unknown>, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      ...corsHeaders(request),
      "Content-Type": "application/json",
      "Cache-Control": "no-store"
    }
  });
}

function coachEmails() {
  return (Deno.env.get("COACH_ADMIN_EMAILS") || "benjaminbenz.fit@gmail.com")
    .split(",")
    .map((email) => email.trim().toLowerCase())
    .filter(Boolean);
}

function safeRedirectTo(value: unknown) {
  if (typeof value !== "string") {
    return "https://benjaminbenz.com/client-invite.html";
  }

  try {
    const url = new URL(value);

    if (!allowedOrigins.has(url.origin) || url.pathname !== "/client-invite.html") {
      return "https://benjaminbenz.com/client-invite.html";
    }

    return url.toString();
  } catch {
    return "https://benjaminbenz.com/client-invite.html";
  }
}

function stringValue(value: unknown) {
  return typeof value === "string" ? value.trim() : "";
}

function normalizeEmail(value: unknown) {
  return stringValue(value).toLowerCase();
}

function manualInviteUrl(data: unknown) {
  if (!data || typeof data !== "object") {
    return "";
  }

  const properties = "properties" in data ? data.properties : undefined;

  if (!properties || typeof properties !== "object") {
    return "";
  }

  const actionLink = "action_link" in properties ? properties.action_link : undefined;

  return typeof actionLink === "string" ? actionLink : "";
}


// Tokens that Supabase's OAuth server issues to connected apps (ChatGPT and
// any other registered client) carry a client_id claim. Coach-admin actions
// are only for the coach's own sign-in, so those tokens are refused here.
// getUser() has already verified the token's signature before this runs.
function isConnectedAppToken(authHeader: string): boolean {
  const token = authHeader.replace(/^Bearer\s+/i, "");
  const payload = token.split(".")[1];
  if (!payload) return true;
  try {
    const json = atob(payload.replace(/-/g, "+").replace(/_/g, "/").padEnd(Math.ceil(payload.length / 4) * 4, "="));
    const claims = JSON.parse(json) as Record<string, unknown>;
    return claims.client_id != null && claims.client_id !== "";
  } catch {
    return true;
  }
}

serve(async (request) => {
  if (request.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders(request) });
  }

  if (request.method !== "POST") {
    return jsonResponse(request, { error: "Use POST." }, 405);
  }

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  const authHeader = request.headers.get("Authorization") || "";

  if (!supabaseUrl || !anonKey || !serviceRoleKey) {
    return jsonResponse(request, { error: "Invite function is missing Supabase secrets." }, 500);
  }

  if (!authHeader.startsWith("Bearer ")) {
    return jsonResponse(request, { error: "Sign in as coach first." }, 401);
  }

  const userClient = createClient(supabaseUrl, anonKey, {
    auth: { persistSession: false },
    global: { headers: { Authorization: authHeader } }
  });
  const { data: userData, error: userError } = await userClient.auth.getUser();
  const callerEmail = userData.user?.email?.toLowerCase();

  if (userError || !callerEmail) {
    return jsonResponse(request, { error: "Could not verify coach login." }, 401);
  }

  if (!coachEmails().includes(callerEmail)) {
    return jsonResponse(request, { error: "This login is not set up as a coach admin." }, 403);
  }

  if (isConnectedAppToken(authHeader)) {
    return jsonResponse(request, { error: "Connected apps can't use coach admin actions. Sign in to FWB Coach directly." }, 403);
  }

  const body = await request.json().catch(() => ({}));
  const safeBody = body && typeof body === "object" ? body as Record<string, unknown> : {};
  const email = normalizeEmail(safeBody.email || safeBody.client_email);
  const clientName = stringValue(safeBody.clientName || safeBody.client_name);
  const redirectTo = safeRedirectTo(safeBody.redirectTo);
  const delivery = safeBody.delivery === undefined ? "email" : safeBody.delivery;

  if (delivery !== "email" && delivery !== "link") {
    return jsonResponse(request, { error: "Choose email or link invitation delivery." }, 400);
  }

  if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) {
    return jsonResponse(request, { error: "Add a valid client email." }, 400);
  }

  const adminClient = createClient(supabaseUrl, serviceRoleKey, {
    auth: { persistSession: false }
  });
  const inviteOptions = {
    redirectTo,
    data: {
      email,
      client_email: email,
      client_name: clientName
    }
  };

  if (delivery === "link") {
    const { data: linkData, error: linkError } = await adminClient.auth.admin.generateLink({
      type: "invite",
      email,
      options: inviteOptions
    });

    if (linkError) {
      return jsonResponse(request, { error: linkError.message || "Could not create an invitation link." }, 400);
    }

    const linkedEmail = normalizeEmail(linkData?.user?.email);
    const actionLink = stringValue(manualInviteUrl(linkData));

    if (linkedEmail !== email || !actionLink) {
      return jsonResponse(request, { error: "Could not verify the invitation link for this client. Try again." }, 502);
    }

    return jsonResponse(request, {
      message: `Invite link ready for ${email}.`,
      email,
      manualInviteUrl: actionLink
    });
  }

  const { data: inviteData, error: inviteError } = await adminClient.auth.admin.inviteUserByEmail(email, inviteOptions);

  if (inviteError) {
    const { data: linkData, error: linkError } = await adminClient.auth.admin.generateLink({
      type: "invite",
      email,
      options: inviteOptions
    });
    const actionLink = linkError ? "" : manualInviteUrl(linkData);

    return jsonResponse(request, {
      error: inviteError.message || "Supabase could not send the invite email. Check Auth email logs and SMTP settings.",
      manualInviteUrl: actionLink || undefined
    }, 400);
  }

  const invitedEmail = normalizeEmail(inviteData?.user?.email);

  if (invitedEmail && invitedEmail !== email) {
    const { data: linkData, error: linkError } = await adminClient.auth.admin.generateLink({
      type: "invite",
      email,
      options: inviteOptions
    });
    const actionLink = linkError ? "" : manualInviteUrl(linkData);

    return jsonResponse(request, {
      error: `Supabase returned ${invitedEmail} instead of ${email}. Invite email was not trusted.`,
      manualInviteUrl: actionLink || undefined
    }, 502);
  }

  if (!invitedEmail) {
    const { data: linkData, error: linkError } = await adminClient.auth.admin.generateLink({
      type: "invite",
      email,
      options: inviteOptions
    });
    const actionLink = linkError ? "" : manualInviteUrl(linkData);

    return jsonResponse(request, {
      error: "Supabase accepted the invite request but did not confirm the invited email.",
      manualInviteUrl: actionLink || undefined
    }, 502);
  }

  return jsonResponse(request, { message: `Invite sent to ${invitedEmail}.`, email: invitedEmail });
});
