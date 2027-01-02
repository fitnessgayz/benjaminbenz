import { createClient } from "npm:@supabase/supabase-js@2.116.0";

type PushJob = {
  queue_id: number;
  notification_id: string;
  device_id: string;
  user_id: string;
  device_token: string;
  environment: "sandbox" | "production";
  bundle_identifier: string;
  notification_kind: string;
  notification_title: string;
  notification_created_at: string;
  notification_read_at: string | null;
  attempts: number;
};

let cachedProviderToken: { value: string; expiresAt: number } | null = null;

function json(value: unknown, status = 200) {
  return new Response(JSON.stringify(value), {
    status,
    headers: { "Content-Type": "application/json", "Cache-Control": "no-store" }
  });
}

function base64url(bytes: Uint8Array) {
  let binary = "";
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary).replace(/=/g, "").replace(/\+/g, "-").replace(/\//g, "_");
}

function text64(value: string) {
  return base64url(new TextEncoder().encode(value));
}

function privateKeyBytes(pem: string) {
  const body = pem
    .replace(/-----BEGIN PRIVATE KEY-----/g, "")
    .replace(/-----END PRIVATE KEY-----/g, "")
    .replace(/\\n/g, "")
    .replace(/\s/g, "");
  const binary = atob(body);
  return Uint8Array.from(binary, (character) => character.charCodeAt(0));
}

async function providerToken(teamID: string, keyID: string, privateKey: string) {
  const now = Math.floor(Date.now() / 1000);
  if (cachedProviderToken && cachedProviderToken.expiresAt > now + 60) {
    return cachedProviderToken.value;
  }

  const header = text64(JSON.stringify({ alg: "ES256", kid: keyID }));
  const claims = text64(JSON.stringify({ iss: teamID, iat: now }));
  const unsigned = `${header}.${claims}`;
  const key = await crypto.subtle.importKey(
    "pkcs8",
    privateKeyBytes(privateKey),
    { name: "ECDSA", namedCurve: "P-256" },
    false,
    ["sign"]
  );
  const signature = await crypto.subtle.sign(
    { name: "ECDSA", hash: "SHA-256" },
    key,
    new TextEncoder().encode(unsigned)
  );
  const value = `${unsigned}.${base64url(new Uint8Array(signature))}`;
  cachedProviderToken = { value, expiresAt: now + 50 * 60 };
  return value;
}

function safeAlert(kind: string, storedTitle: string, bundleIdentifier: string) {
  const productName = bundleIdentifier === "com.benjaminbenz.fwb" ? "GRUNTR" : "FWB Training";
  const genericTitle = `${productName} notification`;
  const titles: Record<string, string> = {
    client_message: "New client message",
    coach_reply: "New message from your coach",
    workout_completed: "Client workout completed",
    check_in_submitted: "Client check-in submitted",
    custom_exercise: "Client added a custom exercise",
    monthly_report: "Monthly report ready",
    general: genericTitle
  };
  const title = (titles[kind] || storedTitle || genericTitle).replace(/\s+/g, " ").trim().slice(0, 120);

  let body = `Open ${productName} to view your update.`;
  if (kind === "monthly_report") body = `Open ${productName} to view your private monthly report.`;
  if (kind === "client_message") body = `Open ${productName} to read and reply.`;
  if (kind === "coach_reply") body = `Open ${productName} to read your coach's message.`;
  return { title, body };
}

// Only these notices may replace the generic Lock Screen text. The Squad ones show
// a member's name, the club one only the club. No alert shows what a message says.
// Their keys are written in the database, and the title must match their wording.
function squadAlert(dedupeKey: string, storedTitle: string) {
  const title = (storedTitle || "").replace(/\s+/g, " ").trim().slice(0, 120);
  if (dedupeKey.startsWith("squad-request:") && title.endsWith(" Wants to Join Your Squad")) {
    return { title, body: "Open GRUNTR to accept or decline." };
  }
  if (dedupeKey.startsWith("partnered_workout:") && title.endsWith(" Invited You to Train Together")) {
    return { title, body: "Open GRUNTR to see the program." };
  }
  if (dedupeKey.startsWith("squad-poke:v1:") && title.endsWith(" Poked You")) {
    return { title, body: "Time to work out?" };
  }
  if (dedupeKey.startsWith("spotter-club:") && title.startsWith("New Message in ")) {
    return { title, body: "Open GRUNTR to read it." };
  }
  return null;
}

function retryDelay(attempts: number) {
  return Math.min(60, Math.max(2, 2 ** Math.max(attempts, 1))) * 60_000;
}

Deno.serve(async (request) => {
  if (request.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const admin = createClient(
    Deno.env.get("SUPABASE_URL") || "",
    Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") || "",
    { auth: { persistSession: false, autoRefreshToken: false } }
  );

  const [{ data: config, error: configError }, teamID, keyID, privateKey] = await Promise.all([
    admin.rpc("fwb_push_config"),
    Promise.resolve(Deno.env.get("APNS_TEAM_ID") || ""),
    Promise.resolve(Deno.env.get("APNS_KEY_ID") || ""),
    Promise.resolve(Deno.env.get("APNS_PRIVATE_KEY") || "")
  ]);
  const requestToken = request.headers.get("Authorization")?.replace(/^Bearer\s+/i, "") || "";
  if (configError || !config?.fwb_push_worker_token || requestToken !== config.fwb_push_worker_token) {
    return json({ error: "Unauthorized" }, 401);
  }
  if (!teamID || !keyID || !privateKey) {
    return json({ error: "APNs delivery is not configured" }, 503);
  }

  let token: string;
  try {
    token = await providerToken(teamID, keyID, privateKey);
  } catch {
    return json({ error: "APNs credentials are invalid" }, 503);
  }

  const { data, error } = await admin.rpc("fwb_claim_native_push_jobs", { p_limit: 50 });
  if (error) return json({ error: "Could not claim native push jobs" }, 500);

  let delivered = 0;
  let disabled = 0;
  for (const job of (data || []) as PushJob[]) {
    const finish = async (lastError: string | null) => {
      await admin.from("fwb_native_push_queue").update({
        delivered_at: new Date().toISOString(),
        locked_at: null,
        last_error: lastError
      }).eq("id", job.queue_id);
    };

    if (job.notification_read_at || Date.now() - Date.parse(job.notification_created_at) > 86_400_000) {
      await finish("Skipped: read or expired");
      continue;
    }

    const { data: settings } = await admin.from("fwb_notification_settings")
      .select("push_enabled,categories")
      .eq("user_id", job.user_id)
      .maybeSingle();
    if (settings?.push_enabled === false || settings?.categories?.[job.notification_kind] === false) {
      await finish("Skipped: disabled");
      continue;
    }

    let alert = safeAlert(job.notification_kind, job.notification_title, job.bundle_identifier);
    if (job.notification_kind === "general" && job.bundle_identifier === "com.benjaminbenz.fwb") {
      // If this lookup fails, the generic alert still goes out.
      const { data: notice } = await admin.from("client_notifications")
        .select("web_dedupe_key")
        .eq("id", job.notification_id)
        .maybeSingle();
      alert = squadAlert(String(notice?.web_dedupe_key || ""), job.notification_title) || alert;
    }

    const host = job.environment === "production" ? "api.push.apple.com" : "api.sandbox.push.apple.com";
    let response: Response;
    try {
      response = await fetch(`https://${host}/3/device/${job.device_token}`, {
        method: "POST",
        headers: {
          authorization: `bearer ${token}`,
          "apns-topic": job.bundle_identifier,
          "apns-push-type": "alert",
          "apns-priority": "10",
          "apns-expiration": String(Math.floor(Date.now() / 1000) + 900),
          "content-type": "application/json"
        },
        body: JSON.stringify({
          aps: {
            alert,
            sound: "default",
            badge: 1
          },
          kind: job.notification_kind,
          notification_id: job.notification_id
        })
      });
    } catch {
      await admin.from("fwb_native_push_queue").update({
        locked_at: null,
        available_at: new Date(Date.now() + retryDelay(job.attempts)).toISOString(),
        last_error: "APNs request failed"
      }).eq("id", job.queue_id);
      continue;
    }

    if (response.ok) {
      delivered += 1;
      await finish(null);
      continue;
    }

    const result = await response.json().catch(() => ({}));
    const reason = String(result.reason || `APNs ${response.status}`).slice(0, 450);
    if (response.status === 410 || ["BadDeviceToken", "DeviceTokenNotForTopic", "Unregistered"].includes(reason)) {
      disabled += 1;
      await admin.from("client_notification_devices").update({ is_active: false }).eq("id", job.device_id);
      await finish(reason);
      continue;
    }

    await admin.from("fwb_native_push_queue").update({
      locked_at: null,
      available_at: new Date(Date.now() + retryDelay(job.attempts)).toISOString(),
      last_error: reason
    }).eq("id", job.queue_id);
  }

  return json({ claimed: (data || []).length, delivered, disabled });
});
