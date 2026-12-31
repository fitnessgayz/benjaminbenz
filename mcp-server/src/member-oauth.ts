import { createCipheriv, createDecipheriv, createHash, randomBytes, timingSafeEqual } from "node:crypto";
import express, { type Express, type Request, type Response } from "express";

import { AuthenticationError, extractBearerToken } from "./auth.js";
import type { MemberConfig } from "./config.js";

// Supabase has no custom scopes: an OAuth token it issues can do whatever the
// member's own login can. So Claude and ChatGPT never receive one. This server
// signs in to Supabase itself and hands out sealed tokens that only it can
// open, which makes them useless anywhere except the member tools here.

export type ConnectedApp = "claude" | "chatgpt";
const scope = "email";
const cookieName = "__Host-gruntr_connect";
const digest = (value: string) => createHash("sha256").update(value).digest("base64url");
const random = () => randomBytes(32).toString("base64url");
const same = (a: string, b: string) => timingSafeEqual(Buffer.from(digest(a)), Buffer.from(digest(b)));

export function appForRedirect(uri: unknown): ConnectedApp | null {
  if (uri === "https://claude.ai/api/mcp/auth_callback") return "claude";
  if (typeof uri === "string"
    && /^https:\/\/chatgpt\.com\/(?:connector\/oauth\/[A-Za-z0-9_-]{1,100}|connector_platform_oauth_redirect)$/.test(uri)) return "chatgpt";
  return null;
}

type Kind = "state" | "code" | "access" | "refresh";
type Sealed = {
  state: { app: ConnectedApp; redirect: string; state?: string; challenge: string; verifier: string; browser: string };
  code: { app: ConnectedApp; redirect: string; challenge: string; verifier: string; code: string };
  access: { token: string };
  refresh: { app: ConnectedApp; token: string };
};

export class TokenSealer {
  constructor(private readonly key: Buffer) {}

  seal<K extends Kind>(kind: K, value: Sealed[K], lifetimeSeconds?: number) {
    const iv = randomBytes(12);
    const cipher = createCipheriv("aes-256-gcm", this.key, iv).setAAD(Buffer.from(kind));
    const expires = lifetimeSeconds === undefined ? null : Date.now() + lifetimeSeconds * 1000;
    const body = Buffer.concat([cipher.update(JSON.stringify({ value, expires }), "utf8"), cipher.final()]);
    return Buffer.concat([iv, cipher.getAuthTag(), body]).toString("base64url");
  }

  open<K extends Kind>(kind: K, sealed: unknown): Sealed[K] | null {
    if (typeof sealed !== "string" || sealed.length > 16_000) return null;
    try {
      const bytes = Buffer.from(sealed, "base64url");
      const decipher = createDecipheriv("aes-256-gcm", this.key, bytes.subarray(0, 12), { authTagLength: 16 })
        .setAAD(Buffer.from(kind)).setAuthTag(bytes.subarray(12, 28));
      const text = Buffer.concat([decipher.update(bytes.subarray(28)), decipher.final()]).toString("utf8");
      const { value, expires } = JSON.parse(text) as { value: Sealed[K]; expires: number | null };
      return expires !== null && expires <= Date.now() ? null : value;
    } catch {
      return null;
    }
  }
}

function oauthError(response: Response, error: string, description: string, status = 400) {
  response.status(status).json({ error, error_description: description });
}

export function registerMemberOAuth(app: Express, config: MemberConfig, authServerUrl: string) {
  const { baseUrl, resource } = config;
  const sealer = new TokenSealer(config.tokenKey);
  const callback = `${baseUrl}/oauth/callback`;
  const single = (value: unknown) => typeof value === "string" ? value : undefined;

  app.get("/.well-known/oauth-protected-resource/gruntr", (_request, response) => {
    response.json({ resource, authorization_servers: [baseUrl], scopes_supported: scope.split(" "),
      bearer_methods_supported: ["header"], resource_name: "GRUNTR" });
  });

  app.get("/.well-known/oauth-authorization-server", (_request, response) => {
    response.json({
      issuer: baseUrl,
      authorization_endpoint: `${baseUrl}/oauth/authorize`,
      token_endpoint: `${baseUrl}/oauth/token`,
      registration_endpoint: `${baseUrl}/oauth/register`,
      response_types_supported: ["code"],
      grant_types_supported: ["authorization_code", "refresh_token"],
      code_challenge_methods_supported: ["S256"],
      token_endpoint_auth_methods_supported: ["none"],
      authorization_response_iss_parameter_supported: true,
      scopes_supported: scope.split(" "),
    });
  });

  // Nothing is stored: there are only two possible apps, told apart by where
  // they return to. A made-up name in the request is ignored.
  app.post("/oauth/register", (request, response) => {
    const uris: unknown = request.body?.redirect_uris;
    const apps = Array.isArray(uris) && uris.length > 0 && uris.length <= 10 ? uris.map(appForRedirect) : [null];
    if (!apps[0] || apps.some((entry) => entry !== apps[0])) {
      return oauthError(response, "invalid_redirect_uri", "GRUNTR only connects to Claude and ChatGPT.");
    }
    response.status(201).json({
      client_id: apps[0], redirect_uris: uris, token_endpoint_auth_method: "none",
      grant_types: ["authorization_code", "refresh_token"], response_types: ["code"], scope,
    });
  });

  app.get("/oauth/authorize", (request, response) => {
    const query = request.query;
    const redirect = single(query.redirect_uri);
    const connectedApp = appForRedirect(redirect);
    // Never redirect until the return address is known to be Claude's or ChatGPT's.
    if (!redirect || !connectedApp || query.client_id !== connectedApp) {
      return oauthError(response, "invalid_request", "GRUNTR only connects to Claude and ChatGPT.");
    }
    const state = single(query.state);
    const challenge = single(query.code_challenge);
    const problem = query.response_type !== "code" ? "unsupported_response_type"
      // The app must name this server, so a look-alike server can't collect GRUNTR sign-ins.
      : query.resource !== resource ? "invalid_target"
      : !challenge || !/^[A-Za-z0-9_-]{43}$/.test(challenge) || query.code_challenge_method !== "S256"
        || (state?.length ?? 0) > 2_000 ? "invalid_request" : null;
    if (problem || !challenge) {
      const back = new URL(redirect);
      back.searchParams.set("error", problem ?? "invalid_request");
      back.searchParams.set("iss", baseUrl);
      if (state) back.searchParams.set("state", state);
      return response.redirect(302, back.href);
    }
    const verifier = random();
    const browser = random();
    response.cookie(cookieName, browser, { httpOnly: true, secure: true, sameSite: "lax", path: "/", maxAge: 900_000 });
    const upstream = new URL(`${authServerUrl}/oauth/authorize`);
    upstream.search = new URLSearchParams({
      response_type: "code", client_id: config.clients[connectedApp].id, redirect_uri: callback, scope,
      code_challenge: digest(verifier), code_challenge_method: "S256",
      state: sealer.seal("state", { app: connectedApp, redirect, state, challenge, verifier, browser: digest(browser) }, 900),
    }).toString();
    response.redirect(302, upstream.href);
  });

  app.get("/oauth/callback", (request, response) => {
    const flow = sealer.open("state", request.query.state);
    const browser = (request.header("cookie") ?? "").split(";").map((part) => part.trim())
      .find((part) => part.startsWith(`${cookieName}=`))?.slice(cookieName.length + 1);
    if (!flow || !browser || !same(digest(browser), flow.browser)) {
      return response.status(400).type("text/plain").send("This connection request expired. Go back to Claude or ChatGPT and connect GRUNTR again.");
    }
    response.clearCookie(cookieName, { httpOnly: true, secure: true, sameSite: "lax", path: "/" });
    const back = new URL(flow.redirect);
    const code = single(request.query.code);
    if (code) {
      back.searchParams.set("code", sealer.seal("code",
        { app: flow.app, redirect: flow.redirect, challenge: flow.challenge, verifier: flow.verifier, code }, 60));
    } else {
      back.searchParams.set("error", "access_denied");
    }
    if (flow.state) back.searchParams.set("state", flow.state);
    back.searchParams.set("iss", baseUrl);
    response.redirect(302, back.href);
  });

  app.post("/oauth/token", express.urlencoded({ extended: false, limit: "32kb" }), async (request, response) => {
    const body = (request.body ?? {}) as Record<string, unknown>;
    let connectedApp: ConnectedApp;
    const upstream = new URLSearchParams();
    if (body.grant_type === "authorization_code") {
      const code = sealer.open("code", body.code);
      if (!code || body.redirect_uri !== code.redirect || body.client_id !== code.app
        || typeof body.code_verifier !== "string" || !same(digest(body.code_verifier), code.challenge)) {
        return oauthError(response, "invalid_grant", "This sign-in is no longer valid. Connect GRUNTR again.");
      }
      connectedApp = code.app;
      // Supabase accepts its own code once, so a replayed sealed code fails there.
      upstream.set("grant_type", "authorization_code");
      upstream.set("code", code.code);
      upstream.set("code_verifier", code.verifier);
      upstream.set("redirect_uri", callback);
    } else if (body.grant_type === "refresh_token") {
      const refresh = sealer.open("refresh", body.refresh_token);
      if (!refresh || (body.client_id !== undefined && body.client_id !== refresh.app)) {
        return oauthError(response, "invalid_grant", "GRUNTR was disconnected. Connect it again.");
      }
      connectedApp = refresh.app;
      upstream.set("grant_type", "refresh_token");
      upstream.set("refresh_token", refresh.token);
    } else {
      return oauthError(response, "unsupported_grant_type", "Use authorization_code or refresh_token.");
    }
    if (body.resource !== undefined && body.resource !== resource) {
      return oauthError(response, "invalid_target", "This sign-in is only for GRUNTR.");
    }
    const client = config.clients[connectedApp];
    // Supabase registers clients with client_secret_basic unless told otherwise.
    const credentials = Buffer.from(`${encodeURIComponent(client.id)}:${encodeURIComponent(client.secret)}`).toString("base64");
    try {
      const result = await fetch(`${authServerUrl}/oauth/token`, {
        method: "POST", body: upstream, signal: AbortSignal.timeout(8_000),
        headers: { Authorization: `Basic ${credentials}`, "Content-Type": "application/x-www-form-urlencoded", Accept: "application/json" },
      });
      if (!result.ok) {
        // 4xx means the member disconnected or the code was used. Anything else is worth a retry.
        return result.status < 500 && result.status !== 429
          ? oauthError(response, "invalid_grant", "GRUNTR was disconnected. Connect it again.")
          : oauthError(response, "temporarily_unavailable", "GRUNTR is busy. Try again shortly.", 503);
      }
      const tokens = await result.json() as { access_token?: string; refresh_token?: string; expires_in?: number };
      if (!tokens.access_token || !tokens.refresh_token || !tokens.expires_in) throw new Error("incomplete");
      response.json({
        access_token: sealer.seal("access", { token: tokens.access_token }, tokens.expires_in),
        refresh_token: sealer.seal("refresh", { app: connectedApp, token: tokens.refresh_token }),
        token_type: "Bearer", expires_in: tokens.expires_in, scope,
      });
    } catch {
      // Never log the request: it holds sign-in material.
      console.error("GRUNTR member token exchange failed");
      oauthError(response, "temporarily_unavailable", "GRUNTR is busy. Try again shortly.", 503);
    }
  });

  return (request: Request) => {
    const access = sealer.open("access", extractBearerToken(request.header("authorization")));
    if (!access) throw new AuthenticationError("Connect GRUNTR again.");
    return `Bearer ${access.token}`;
  };
}
