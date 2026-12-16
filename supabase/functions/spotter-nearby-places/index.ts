// Spotter "Gyms near you" for the web client (gruntr.app). Runs the same venue searches as
// GRUNTR iOS 1439 through the Apple Maps Server API. The Apple key stays in Supabase secrets.
// The caller sends a location already rounded to ~1 km; it is used for the search only and never stored.
import { createClient } from "jsr:@supabase/supabase-js@2";
import { searchNearby } from "./apple.ts";
import type { Place } from "./places.ts";

const origins = new Set(["https://gruntr.app", "https://www.gruntr.app", "https://benjaminbenz.com", "https://www.benjaminbenz.com"]);
const cacheMs = 6 * 60 * 60 * 1000;
const cache = new Map<string, { at: number; places: Place[] }>();
const recent = new Map<string, number[]>();

function headers(request: Request) {
  const origin = request.headers.get("Origin") || "https://gruntr.app";
  return {
    "Access-Control-Allow-Origin": origins.has(origin) || /^http:\/\/(localhost|127\.0\.0\.1):\d+$/.test(origin) ? origin : "https://gruntr.app",
    "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
    "Access-Control-Allow-Methods": "POST, OPTIONS",
    "Content-Type": "application/json",
    "Cache-Control": "private, no-store",
    "Vary": "Origin",
  };
}

function reply(request: Request, data: unknown, status = 200) {
  return new Response(JSON.stringify(data), { status, headers: headers(request) });
}

Deno.serve(async (request) => {
  if (request.method === "OPTIONS") return new Response(null, { headers: headers(request) });
  if (request.method !== "POST") return reply(request, { error: "POST required" }, 405);
  const url = Deno.env.get("SUPABASE_URL") || "";
  const anon = Deno.env.get("SUPABASE_ANON_KEY") || "";
  const jwt = request.headers.get("Authorization")?.replace(/^Bearer\s+/i, "") || "";
  if (!url || !anon || !jwt) return reply(request, { error: "Unauthorized" }, 401);
  const authClient = createClient(url, anon, { global: { headers: { Authorization: `Bearer ${jwt}` } } });
  const { data: auth, error: authError } = await authClient.auth.getUser(jwt);
  if (authError || !auth.user) return reply(request, { error: "Sign in to see gyms near you" }, 401);

  let payload: Record<string, unknown>;
  try {
    const parsed = await request.json();
    if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) throw new Error("Invalid request");
    payload = parsed;
  } catch { return reply(request, { error: "Invalid request" }, 400); }
  const latitude = Number(payload.latitude);
  const longitude = Number(payload.longitude);
  if (!Number.isFinite(latitude) || !Number.isFinite(longitude) || Math.abs(latitude) > 90 || Math.abs(longitude) > 180) {
    return reply(request, { error: "Invalid location" }, 400);
  }
  // Snap to a shared ~1 km grid (clients already send it rounded) so searches are shared and cacheable.
  const lat = Math.round(latitude * 100) / 100;
  const lon = Math.round(longitude * 100) / 100;
  const key = `${lat.toFixed(2)}:${lon.toFixed(2)}`;
  const cached = cache.get(key);
  if (cached && Date.now() - cached.at < cacheMs) return reply(request, { places: cached.places, center: { latitude: lat, longitude: lon }, cached: true, attribution: "Apple Maps" });

  // Each fresh search is ~60 Apple calls, so cap fresh searches per person.
  const now = Date.now();
  const mine = (recent.get(auth.user.id) || []).filter((at) => now - at < 60 * 60 * 1000);
  if (mine.length >= 10) return reply(request, { error: "Too many searches. Try again in a bit." }, 429);
  recent.set(auth.user.id, [...mine, now]);

  try {
    const places = await searchNearby(lat, lon);
    cache.set(key, { at: Date.now(), places });
    if (cache.size > 500) cache.delete(cache.keys().next().value!);
    return reply(request, { places, center: { latitude: lat, longitude: lon }, cached: false, attribution: "Apple Maps" });
  } catch (error) {
    console.error("spotter-nearby-places", error instanceof Error ? error.message : error);
    if (cached) return reply(request, { places: cached.places, center: { latitude: lat, longitude: lon }, cached: true, stale: true, attribution: "Apple Maps" });
    return reply(request, { error: "Gyms near you is unavailable right now. Try again shortly." }, 503);
  }
});
