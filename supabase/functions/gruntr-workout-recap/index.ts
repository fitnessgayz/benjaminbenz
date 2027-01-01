import { createClient } from "jsr:@supabase/supabase-js@2.120.0";
import { buildRecapEvidence, modelInput, renderRecap } from "./recap.mjs";
import { openAIModel } from "../_shared/openai-model.mjs";
import { AI_TOTAL_MESSAGE, takeAIDailyTotal } from "../_shared/ai-daily-total.mjs";

const allowedOrigins = new Set(["https://gruntr.app", "https://www.gruntr.app"]);
const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const schema = {
  type: "object", additionalProperties: false, required: ["fact_ids", "option_ids"],
  properties: {
    fact_ids: { type: "array", items: { type: "integer" } },
    option_ids: { type: "array", items: { type: "integer" } },
  },
};

Deno.serve(async (request) => {
  const origin = request.headers.get("Origin");
  const headers = {
    "Access-Control-Allow-Origin": origin && allowedOrigins.has(origin) ? origin : "https://gruntr.app",
    "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Cache-Control": "no-store", "Vary": "Origin", "Content-Type": "application/json",
  };
  const reply = (body: object, status = 200) => Response.json(body, { status, headers });
  if (request.method === "OPTIONS") return new Response(null, { status: 204, headers });
  if (request.method !== "POST") return reply({ error: "Use POST." }, 405);
  if (origin && !allowedOrigins.has(origin)) return reply({ error: "This app origin is unsupported." }, 403);

  const authorization = request.headers.get("Authorization") || "";
  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  const openAIKey = Deno.env.get("OPENAI_API_KEY");
  if (!authorization.startsWith("Bearer ")) return reply({ error: "Sign in to get an Atari recap." }, 401);
  if (!supabaseUrl || !anonKey || !serviceKey) return reply({ error: "Atari is temporarily unavailable." }, 503);

  const userClient = createClient(supabaseUrl, anonKey, {
    auth: { persistSession: false }, global: { headers: { Authorization: authorization } },
  });
  const { data: { user }, error: authError } = await userClient.auth.getUser();
  const email = user?.email?.trim().toLowerCase();
  if (authError || !user?.id || !email || !user.email_confirmed_at || user.is_anonymous) return reply({ error: "Sign in to get an Atari recap." }, 401);

  const body = await request.json().catch(() => null);
  const sessionID = typeof body?.session_id === "string" ? body.session_id.toLowerCase() : "";
  if (!uuid.test(sessionID)) return reply({ error: "Open a completed workout to get a recap." }, 400);
  const readConsent = () => userClient.rpc("gruntr_atari_consent", { p_account_id: user.id });
  const consent = await readConsent();
  if (consent.error) return reply({ error: "Atari couldn’t check your privacy settings. Try again." }, 503);
  if (consent.data !== true) return reply({ error: "Allow Atari AI in Privacy to get a recap." }, 403);
  const { data: snapshot, error: snapshotError } = await userClient.rpc("gruntr_workout_recap_evidence", {
    p_session_id: sessionID, p_email: email,
  });
  if (snapshotError) return reply({ error: "Atari couldn’t load your workout history. Try again." }, 503);
  if (!snapshot?.current?.length || snapshot.current.some((row: { completed_at: string }) =>
    !Number.isFinite(Date.parse(row.completed_at)))) {
    return reply({ error: "Atari can analyze this workout after its completed sets sync." }, 404);
  }
  const evidence = buildRecapEvidence(
    snapshot.current, snapshot.recent, snapshot.history_complete === true,
  );
  const input = modelInput(evidence);
  const recapForSnapshot = (recap: ReturnType<typeof renderRecap>) => snapshot.application_current === true ? recap : {
    ...recap, recommendations: recap.recommendations.map(({ application: _application, ...recommendation }) => recommendation),
  };
  const hash = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(JSON.stringify(["recap-v3", evidence])));
  const fingerprint = Array.from(new Uint8Array(hash), byte => byte.toString(16).padStart(2, "0")).join("");

  const service = createClient(supabaseUrl, serviceKey, { auth: { persistSession: false } });
  const { data: reservation, error: reservationError } = await service.rpc("gruntr_reserve_workout_recap", {
    p_owner_id: user.id, p_session_id: sessionID, p_fingerprint: fingerprint,
  });
  if (reservationError) return reply({ error: "Atari is temporarily unavailable." }, 503);
  if (reservation?.status === "ready") return reply({ recap: recapForSnapshot(reservation.recap) });
  if (reservation?.status === "pending") return reply({ error: "Atari is already preparing this recap. Try again shortly." }, 409);
  if (reservation?.status === "limited") return reply({ error: "You’ve reached today’s Atari recap limit." }, 429);
  if (reservation?.status !== "reserved" || !reservation.reservation_id) return reply({ error: "Atari is temporarily unavailable." }, 503);

  const updateReservation = (values: object) => service.from("gruntr_workout_recaps").update(values)
    .eq("owner_id", user.id).eq("session_id", sessionID).eq("reservation_id", reservation.reservation_id);
  try {
    if (!openAIKey) throw new Error("Atari model unavailable");
    const latestConsent = await readConsent();
    if (latestConsent.error) throw new Error("Atari consent unavailable");
    if (latestConsent.data !== true) {
      await updateReservation({ lease_until: new Date().toISOString() });
      return reply({ error: "Allow Atari AI in Privacy to get a recap." }, 403);
    }
    if (!await takeAIDailyTotal(service, Deno.env)) {
      await updateReservation({ lease_until: new Date().toISOString() });
      return reply({ error: AI_TOTAL_MESSAGE }, 429);
    }
    // Only numbered, pseudonymous exercise facts and allowed choices go to OpenAI.
    const response = await fetch("https://api.openai.com/v1/responses", {
      method: "POST", signal: AbortSignal.timeout(12000),
      headers: { Authorization: `Bearer ${openAIKey}`, "Content-Type": "application/json" },
      body: JSON.stringify({
        ...openAIModel(Deno.env.get("GRUNTR_RECAP_OPENAI_MODEL")),
        store: false, max_output_tokens: 180,
        input: [
          { role: "system", content: "You are Atari, a concise workout recap assistant. Select up to two fact IDs highlighting training and up to three allowed option IDs using the supplied history evidence. Prefer supported progression or rep increases where relevant, otherwise holding a steady load or a controlled light warm-up tempo. Select at most one option per exercise. Never add exercise names, free text, or any other instruction. Whenever options are supplied, select at least one. Return empty option_ids only if there are no options." },
          { role: "user", content: JSON.stringify(input) },
        ],
        text: { format: { type: "json_schema", name: "gruntr_recap_choices", strict: true, schema } },
      }),
    });
    if (!response.ok) throw new Error("Recap request failed");
    const output = await response.json();
    const message = output.output?.find((item: { type: string }) => item.type === "message");
    const text = message?.content?.find((item: { type: string }) => item.type === "output_text")?.text;
    if (output.status !== "completed" || typeof text !== "string") throw new Error("Incomplete recap");
    const choices = JSON.parse(text);
    if (!Array.isArray(choices?.fact_ids) || !Array.isArray(choices?.option_ids)) throw new Error("Invalid recap");
    const recap = renderRecap(evidence, choices);
    const saved = await updateReservation({ recap, lease_until: new Date().toISOString() }).select("reservation_id").maybeSingle();
    if (saved.error || !saved.data) throw new Error("Recap write failed");
    return reply({ recap: recapForSnapshot(recap) });
  } catch {
    await updateReservation({ lease_until: new Date().toISOString() });
    return reply({ error: "Atari couldn’t generate a recap right now. Try again." }, 503);
  }
});
