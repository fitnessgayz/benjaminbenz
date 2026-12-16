// Apple Maps Server API calls for spotter-nearby-places: token minting and the iOS 1439 venue searches.
import { classify, type Place, searchQueries, searchRegion, sortPlaces, usesFitnessFilter } from "./places.ts";

let appleToken: { value: string; expires: number } | null = null;

const base64url = (bytes: Uint8Array) => btoa(String.fromCharCode(...bytes)).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
const encode = (value: unknown) => base64url(new TextEncoder().encode(JSON.stringify(value)));

/** ES256 developer token for the Maps Server API (header kid, payload iss + scope server_api). */
export async function developerToken() {
  const teamId = Deno.env.get("APPLE_MAPS_TEAM_ID") || "";
  const keyId = Deno.env.get("APPLE_MAPS_KEY_ID") || "";
  const pem = (Deno.env.get("APPLE_MAPS_PRIVATE_KEY") || "").replace(/\\n/g, "\n");
  if (!teamId || !keyId || !pem.includes("PRIVATE KEY")) throw new Error("Apple Maps is not configured");
  const der = Uint8Array.from(atob(pem.replace(/-----[^-]+-----/g, "").replace(/\s+/g, "")), (c) => c.charCodeAt(0));
  const key = await crypto.subtle.importKey("pkcs8", der, { name: "ECDSA", namedCurve: "P-256" }, false, ["sign"]);
  const now = Math.floor(Date.now() / 1000);
  const body = `${encode({ alg: "ES256", kid: keyId, typ: "JWT" })}.${encode({ iss: teamId, iat: now, exp: now + 1800, scope: "server_api" })}`;
  const signature = new Uint8Array(await crypto.subtle.sign({ name: "ECDSA", hash: "SHA-256" }, key, new TextEncoder().encode(body)));
  return `${body}.${base64url(signature)}`;
}

async function accessToken() {
  if (appleToken && appleToken.expires > Date.now() + 60_000) return appleToken.value;
  const response = await fetch("https://maps-api.apple.com/v1/token", {
    headers: { Authorization: `Bearer ${await developerToken()}` }, signal: AbortSignal.timeout(8000),
  });
  if (!response.ok) throw new Error(`Apple Maps token ${response.status}`);
  const data = await response.json();
  appleToken = { value: data.accessToken, expires: Date.now() + Number(data.expiresInSeconds || 1800) * 1000 };
  return appleToken.value;
}

export async function searchNearby(latitude: number, longitude: number) {
  const token = await accessToken();
  const region = searchRegion(latitude, longitude);
  const queries = searchQueries();
  const found: Omit<Place, "distance_m">[] = [];
  let failures = 0;
  let next = 0;
  async function worker() {
    while (next < queries.length) {
      const query = queries[next++];
      const params = new URLSearchParams({
        q: query.name, searchLocation: `${latitude},${longitude}`, searchRegion: region,
        resultTypeFilter: "Poi", lang: "en-US",
      });
      if (usesFitnessFilter(query)) params.set("includePoiCategories", "FitnessCenter");
      try {
        const response = await fetch(`https://maps-api.apple.com/v1/search?${params}`, {
          headers: { Authorization: `Bearer ${token}` }, signal: AbortSignal.timeout(8000),
        });
        if (!response.ok) { failures++; continue; }
        const data = await response.json();
        for (const item of Array.isArray(data.results) ? data.results : []) {
          const place = classify(item, query);
          if (place) found.push(place);
        }
      } catch { failures++; }
    }
  }
  await Promise.all(Array.from({ length: 6 }, worker));
  if (failures === queries.length) throw new Error("Apple Maps search failed");
  return sortPlaces(found, latitude, longitude).slice(0, 60);
}

