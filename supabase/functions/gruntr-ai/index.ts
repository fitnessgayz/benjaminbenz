import { createClient } from "jsr:@supabase/supabase-js@2.120.0";
import { exactKeys, programInput, programRequest, routineImportRequest, swapInput, swapRequest } from "./inputs.mjs";
import { cleanPortrait, classifyPhoto, generateProgram, improveRoutineImportWithOpenAI, rankSwap } from "./providers.mjs";
import { openAIModel } from "../_shared/openai-model.mjs";
import { AI_TOTAL_MESSAGE, takeAIDailyTotal } from "../_shared/ai-daily-total.mjs";

const flags = {
  program_builder: "GRUNTR_ENABLE_AI_PROGRAM_BUILDER",
  exercise_swap_claude: "GRUNTR_ENABLE_EXERCISE_SWAP",
  photo_moderation: "GRUNTR_ENABLE_COMMUNITY_MODERATION",
  routine_import: "GRUNTR_ENABLE_AI_IMPORT",
} as const;
type Feature = keyof typeof flags;
const origins = new Set(["https://gruntr.app", "https://www.gruntr.app"]);
const uuid = /^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i;

async function hash(value: string | Uint8Array) {
  const data = typeof value === "string" ? new TextEncoder().encode(value) : new Uint8Array(value);
  const digest = await crypto.subtle.digest("SHA-256", data);
  return Array.from(new Uint8Array(digest), (byte) => byte.toString(16).padStart(2, "0")).join("");
}

function encodeImage(image: Uint8Array): string {
  let bytes = "";
  for (let offset = 0; offset < image.length; offset += 8192) {
    bytes += String.fromCharCode(...image.subarray(offset, offset + 8192));
  }
  return btoa(bytes);
}

Deno.serve(async (request) => {
  const origin = request.headers.get("Origin");
  const headers = { "Access-Control-Allow-Origin": origin || "https://gruntr.app",
    "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
    "Access-Control-Allow-Methods": "POST, OPTIONS", "Cache-Control": "no-store", "Vary": "Origin" };
  const reply = (value: object, status = 200) => Response.json(value, { status, headers });
  if (origin && !origins.has(origin)) return new Response(null, { status: 403 });
  if (request.method === "OPTIONS") return new Response(null, { status: 204, headers });
  if (request.method !== "POST") return reply({ error: "Use POST." }, 405);
  const route = new URL(request.url).pathname.split("/").at(-1) as Feature;
  // Import is available to signed-in members after explicit per-feature consent.
  // The other AI routes retain their separate rollout flags.
  if (!Object.hasOwn(flags, route) || (route !== "routine_import" && Deno.env.get(flags[route]) !== "true")) {
    return reply({ error: "Feature unavailable." }, 404);
  }

  const feature = route === "exercise_swap_claude" ? "exercise_swap" : route;
  const authorization = request.headers.get("Authorization") ?? "";
  const supabaseURL = Deno.env.get("SUPABASE_URL");
  const publicKey = Deno.env.get("SUPABASE_ANON_KEY");
  const serverKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  const apiKey = Deno.env.get(
    feature === "photo_moderation" || feature === "routine_import" ? "OPENAI_API_KEY" : "ANTHROPIC_API_KEY"
  );
  if (!authorization.startsWith("Bearer ")) return reply({ error: "Sign in to continue." }, 401);
  if (!supabaseURL || !publicKey || !serverKey || !apiKey) return reply({ error: "Feature unavailable." }, 503);
  const member = createClient(supabaseURL, publicKey, {
    auth: { persistSession: false }, global: { headers: { Authorization: authorization } },
  });
  const service = createClient(supabaseURL, serverKey, { auth: { persistSession: false } });
  const { data: { user }, error: authError } = await member.auth.getUser();
  if (authError || !user?.id || user.is_anonymous || !user.email_confirmed_at) {
    return reply({ error: "Sign in to continue." }, 401);
  }
  const stillAllowed = async () => {
    const { data, error } = await member.rpc("gruntr_ai_consent", { p_feature: route });
    return !error && data === true;
  };
  if (!await stillAllowed()) return reply({ error: "Permission required." }, 403);

  const content = await request.text().catch(() => "");
  if (content.length > 4096) return reply({ error: "Invalid request." }, 400);
  let decoded;
  try { decoded = JSON.parse(content); } catch { return reply({ error: "Invalid request." }, 400); }

  const anthropicModel = Deno.env.get("GRUNTR_PROGRAM_ANTHROPIC_MODEL") ?? "claude-sonnet-5-5";
  const swapModel = Deno.env.get("GRUNTR_SWAP_ANTHROPIC_MODEL") ?? "claude-haiku-5-5";
  let requestFingerprint: string;
  let run: () => Promise<object | null>;
  let photo: { kind: string; id: string } | undefined;
  if (feature === "photo_moderation") {
    if (!exactKeys(decoded, ["kind", "photo_id"]) || !["squad", "spotter"].includes(decoded.kind)
        || typeof decoded.photo_id !== "string" || !uuid.test(decoded.photo_id)) {
      return reply({ error: "Invalid photo." }, 400);
    }
    photo = { kind: decoded.kind, id: decoded.photo_id };
    const found = await service.rpc("gruntr_ai_pending_photo", {
      p_user_id: user.id, p_kind: photo.kind, p_photo_id: photo.id,
    });
    if (found.error || !found.data?.path || !found.data?.bucket) return reply({ error: "Photo unavailable." }, 404);
    const file = await service.storage.from(found.data.bucket).download(found.data.path);
    if (file.error || !file.data || file.data.size > 3_000_000) return reply({ error: "Photo unavailable." }, 404);
    const jpeg = cleanPortrait(new Uint8Array(await file.data.arrayBuffer()));
    if (!jpeg) return reply({ error: "Photo could not be screened." }, 422);
    requestFingerprint = await hash(`photo-v1:${await hash(jpeg)}`);
    run = () => classifyPhoto(fetch, apiKey, encodeImage(jpeg), stillAllowed);
  } else if (feature === "routine_import") {
    const input = routineImportRequest(decoded);
    if (!input) return reply({ error: "Invalid workout text." }, 400);
    const model = openAIModel(Deno.env.get("GRUNTR_IMPORT_OPENAI_MODEL"));
    requestFingerprint = await hash(JSON.stringify(["v1", feature, model, input]));
    run = () => improveRoutineImportWithOpenAI(fetch, apiKey, model, input, stillAllowed);
  } else {
    const base = feature === "program_builder" ? programRequest(decoded) : swapRequest(decoded);
    if (!base) return reply({ error: "Invalid preferences." }, 400);
    if (feature === "program_builder") {
      const coach = await service.rpc("gruntr_ai_has_active_coach_plan", { p_user_id: user.id });
      if (coach.error || coach.data !== false) return reply({ error: "Program builder unavailable." }, 409);
    }
    const catalog = await member.storage.from("gruntr-movekit").download("current.json");
    if (catalog.error || !catalog.data) return reply({ error: "Library unavailable." }, 503);
    const manifest = await catalog.data.text().then((text) => JSON.parse(text)).catch(() => null);
    if (!Array.isArray(manifest?.exercises)) return reply({ error: "Library unavailable." }, 503);
    const input = feature === "program_builder" ? programInput(base, manifest.exercises) : swapInput(base, manifest.exercises);
    if (!input) return reply({ error: "Try a different exercise or equipment list." }, 422);
    const model = feature === "program_builder" ? anthropicModel : swapModel;
    requestFingerprint = await hash(JSON.stringify(["v2", route, manifest.version, model, input]));
    run = feature === "program_builder"
      ? () => generateProgram(fetch, apiKey, model, input, stillAllowed)
      : () => rankSwap(fetch, apiKey, model, input, stillAllowed);
  }

  const ids = { p_user_id: user.id, p_feature: feature, p_fingerprint: requestFingerprint };
  const { data: claim, error: claimError } = await service.rpc("gruntr_ai_reserve_request", ids);
  if (claimError) return reply({ error: "Feature unavailable." }, 503);
  const recordLabel = async (result: object) => {
    if (!photo) return true;
    const { data, error } = await service.rpc("gruntr_ai_label_photo", {
      p_user_id: user.id, p_kind: photo.kind, p_photo_id: photo.id, p_result: result,
    });
    return !error && data === true;
  };
  if (claim?.status === "ready") {
    if (!await stillAllowed()) return reply({ error: "Permission required." }, 403);
    if (!await recordLabel(claim.result)) return reply({ error: "Photo unavailable." }, 409);
    return reply({ result: claim.result });
  }
  if (claim?.status === "limited") return reply({ error: "Daily limit reached." }, 429);
  if (claim?.status === "pending") return reply({ error: "Request already in progress." }, 409);
  if (claim?.status !== "reserved" || !claim.lease_id) return reply({ error: "Feature unavailable." }, 503);
  // Photo checks stay outside the all-members total so uploads are never blocked.
  if (feature !== "photo_moderation" && !await takeAIDailyTotal(service, Deno.env)) {
    await service.rpc("gruntr_ai_finish_request", { ...ids, p_lease_id: claim.lease_id, p_result: null });
    return reply({ error: AI_TOTAL_MESSAGE }, 429);
  }

  const finish = (result: object | null) => service.rpc("gruntr_ai_finish_request", {
    ...ids, p_lease_id: claim.lease_id, p_result: result,
  });
  try {
    const result = await run();
    if (!result || !await stillAllowed()) {
      await finish(null);
      return reply({ error: "Permission required." }, 403);
    }
    if (!await recordLabel(result)) {
      await finish(null);
      return reply({ error: "Photo unavailable." }, 409);
    }
    const saved = await finish(result);
    if (saved.error || saved.data !== true) return reply({ error: "Request expired." }, 409);
    return reply({ result });
  } catch (error) {
    const message = error instanceof Error ? error.message : "unknown";
    const failure = /^Provider HTTP [1-5]\d\d$/.test(message) ? message
      : message.startsWith("Invalid routine import (") ? message
      : error instanceof Error && error.name === "TimeoutError" ? "provider timeout"
      : "provider or validation error";
    console.error("gruntr-ai request failed", { feature, failure });
    await finish(null);
    return reply({ error: "Could not prepare a result." }, 503);
  }
});
