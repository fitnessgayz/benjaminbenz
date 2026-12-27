import { createClient } from "jsr:@supabase/supabase-js@2";
import { serve } from "https://deno.land/std@0.224.0/http/server.ts";

const allowedOrigins = new Set([
  "https://benjaminbenz.com",
  "https://www.benjaminbenz.com",
  "http://127.0.0.1:4177",
  "http://localhost:4177",
  "http://127.0.0.1:4191",
  "http://localhost:4191",
  "http://127.0.0.1:4192",
  "http://localhost:4192"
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

function stringValue(value: unknown) {
  return typeof value === "string" ? value.trim() : "";
}

function emailList(value: string) {
  return value
    .split(",")
    .map((email) => email.trim())
    .filter(Boolean);
}

function validEmail(value: string) {
  return /^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(value);
}


async function sha256Hex(value: string) {
  const hash = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(value));
  return Array.from(new Uint8Array(hash), (byte) => byte.toString(16).padStart(2, "0")).join("");
}

function callerAddress(request: Request) {
  return (request.headers.get("cf-connecting-ip") ||
    request.headers.get("x-forwarded-for")?.split(",")[0] ||
    request.headers.get("x-real-ip") ||
    "unknown").trim().toLowerCase();
}

function limitFromEnv(name: string, fallback: number) {
  const parsed = Math.floor(Number(Deno.env.get(name) || fallback));
  return Number.isFinite(parsed) && parsed > 0 ? parsed : fallback;
}

// Only hashes are stored, never the visitor's IP address or email.
async function contactAllowance(request: Request, email: string): Promise<"ok" | "limited" | "unavailable"> {
  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!supabaseUrl || !serviceRoleKey) return "unavailable";
  const admin = createClient(supabaseUrl, serviceRoleKey, { auth: { persistSession: false } });
  const checks: Array<[string, number]> = [
    [`ip:${await sha256Hex(callerAddress(request))}`, limitFromEnv("CONTACT_DAILY_LIMIT_PER_VISITOR", 5)],
    [`email:${await sha256Hex(email)}`, limitFromEnv("CONTACT_DAILY_LIMIT_PER_EMAIL", 3)],
    ["site", limitFromEnv("CONTACT_DAILY_LIMIT_SITE", 100)]
  ];
  for (const [subject, limit] of checks) {
    const { data, error } = await admin.rpc("consume_daily_allowance", {
      p_feature: "contact_form",
      p_subject: subject,
      p_daily_limit: limit
    });
    if (error) return "unavailable";
    if (data !== true) return "limited";
  }
  return "ok";
}

serve(async (request) => {
  if (request.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders(request) });
  }

  if (request.method !== "POST") {
    return jsonResponse(request, { error: "Use POST." }, 405);
  }

  const origin = request.headers.get("Origin") || "https://benjaminbenz.com";

  if (!allowedOrigins.has(origin)) {
    return jsonResponse(request, { error: "Origin is not allowed." }, 403);
  }

  const resendApiKey = Deno.env.get("RESEND_API_KEY");
  const fromEmail = Deno.env.get("CONTACT_MESSAGE_FROM") ||
    Deno.env.get("PASSWORD_NOTIFICATION_FROM") ||
    "";
  const notifyEmails = emailList(
    Deno.env.get("CONTACT_MESSAGE_EMAILS") ||
    Deno.env.get("PASSWORD_NOTIFICATION_EMAILS") ||
    Deno.env.get("COACH_ADMIN_EMAILS") ||
    "fwb@benjaminbenz.com"
  );

  if (!resendApiKey || !fromEmail || notifyEmails.length === 0) {
    return jsonResponse(request, { error: "Contact email is not configured." }, 500);
  }

  const body = await request.json().catch(() => ({}));
  const safeBody = body && typeof body === "object" ? body as Record<string, unknown> : {};
  const honeypot = stringValue(safeBody.website);

  if (honeypot) {
    return jsonResponse(request, { message: "Inquiry sent." });
  }

  const name = stringValue(safeBody.name);
  const email = stringValue(safeBody.email).toLowerCase();
  const phone = stringValue(safeBody.phone);
  const message = stringValue(safeBody.message);

  if (!name || !validEmail(email)) {
    return jsonResponse(request, { error: "Add your name and a valid email." }, 400);
  }

  if (name.length > 120 || email.length > 180 || phone.length > 60 || message.length > 2000) {
    return jsonResponse(request, { error: "Message is too long." }, 400);
  }

  // Limit how often one visitor, one reply-to address, and the whole site can
  // send, so the form can't be used to flood the inbox or burn the email quota.
  const allowance = await contactAllowance(request, email);
  if (allowance === "unavailable") {
    return jsonResponse(request, { error: "Contact form is not available right now. Email support@gruntr.app instead." }, 503);
  }
  if (allowance === "limited") {
    return jsonResponse(request, { error: "Too many messages today. Please try again tomorrow or email support@gruntr.app." }, 429);
  }

  const submittedAt = new Date().toISOString();
  const emailText = [
    "New coaching inquiry from benjaminbenz.com.",
    "",
    `Name: ${name}`,
    `Email: ${email}`,
    `Phone: ${phone || "Not provided"}`,
    `Submitted at: ${submittedAt}`
  ];

  if (message) {
    emailText.push("", "Message:", message);
  }

  const resendResponse = await fetch("https://api.resend.com/emails", {
    method: "POST",
    headers: {
      "Authorization": `Bearer ${resendApiKey}`,
      "Content-Type": "application/json"
    },
    body: JSON.stringify({
      from: fromEmail,
      to: notifyEmails,
      reply_to: email,
      subject: `Website coaching inquiry from ${name}`,
      text: emailText.join("\n")
    })
  });

  if (!resendResponse.ok) {
    // Keep the provider's error text in the function logs, not in the reply.
    console.error("send-contact-message: Resend rejected the email", resendResponse.status);

    return jsonResponse(request, { error: "Could not send inquiry." }, 502);
  }

  return jsonResponse(request, { message: "Inquiry sent." });
});
