import { createHash, randomBytes } from "node:crypto";
import type { Server } from "node:http";
import { Client } from "@modelcontextprotocol/sdk/client/index.js";
import { StreamableHTTPClientTransport } from "@modelcontextprotocol/sdk/client/streamableHttp.js";
import express from "express";
import { afterAll, beforeAll, describe, expect, it } from "vitest";

import { createApp } from "../src/app.js";
import { loadConfig } from "../src/config.js";
import { TokenSealer } from "../src/member-oauth.js";

// A stand-in Supabase with two made-up members. Rows carry private fields on
// purpose, so the tests can prove none of them reach Claude or ChatGPT.
const people = {
  alice: { id: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa", email: "alice@example.test", lift: 130 },
  bob: { id: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb", email: "bob@example.test", lift: 999 },
};
type Name = keyof typeof people;
const secrets = ["SECRET_NOTE", "SECRET_GYM", "SECRET_COACH", "SECRET_GOAL", "SECRET_ANSWER", "SECRET_INSTRUCTIONS"];
const today = new Date().toISOString().slice(0, 10);
const env = {
  PUBLIC_BASE_URL: "https://mcp.benjaminbenz.com", SUPABASE_PUBLISHABLE_KEY: "sb_publishable_abcdefghijklmnopqrstuvwxyz",
  MEMBER_BASE_URL: "https://mcp.gruntr.app", MEMBER_TOKEN_KEY: randomBytes(32).toString("base64"),
  MEMBER_CLAUDE_CLIENT_ID: "11111111-1111-4111-8111-111111111111", MEMBER_CLAUDE_CLIENT_SECRET: "claude-secret-claude-secret",
  MEMBER_CHATGPT_CLIENT_ID: "22222222-2222-4222-8222-222222222222", MEMBER_CHATGPT_CLIENT_SECRET: "chatgpt-secret-chatgpt-secret",
};
const claudeBasic = `Basic ${Buffer.from(`${env.MEMBER_CLAUDE_CLIENT_ID}:${env.MEMBER_CLAUDE_CLIENT_SECRET}`).toString("base64")}`;
const claude = "https://claude.ai/api/mcp/auth_callback";
const resource = "https://mcp.gruntr.app/gruntr";
const s256 = (value: string) => createHash("sha256").update(value).digest("base64url");

describe("member connection to Claude and ChatGPT", () => {
  let upstream: Server; let server: Server; let base = ""; let upstreamBase = "";
  const live = new Set<Name>(); const usedCodes = new Set<string>();
  const upstreamCalls: { method: string; url: string }[] = [];

  beforeAll(async () => {
    const fake = express();
    fake.use(express.urlencoded({ extended: false }), express.json());
    const who = (header?: string) => (["alice", "bob"] as Name[]).find((name) => header === `Bearer supabase-${name}` && live.has(name));
    fake.post("/auth/v1/oauth/token", (request, response) => {
      const { grant_type, code, refresh_token, code_verifier } = request.body;
      const name = (grant_type === "refresh_token" ? refresh_token : code)?.split("-")[1] as Name;
      if (request.header("authorization") !== claudeBasic || !people[name] || usedCodes.has(code)
        || (grant_type === "refresh_token" ? !live.has(name) : !code_verifier)) return void response.status(400).json({ error: "invalid_grant" });
      if (code) { usedCodes.add(code); live.add(name); }
      response.json({ access_token: `supabase-${name}`, refresh_token: `refresh-${name}`, expires_in: 3600 });
    });
    fake.get("/auth/v1/user", (request, response) => {
      const name = who(request.header("authorization"));
      if (!name) return void response.status(403).json({ code: 403, msg: "session missing" });
      response.json({ id: people[name].id, email: people[name].email, aud: "authenticated", app_metadata: {}, user_metadata: {}, created_at: today });
    });
    fake.all("/rest/v1/:table", (request, response) => {
      upstreamCalls.push({ method: request.method, url: request.url });
      const name = who(request.header("authorization"));
      if (!name) return void response.status(401).json({ message: "no" });
      const single = request.header("accept")?.includes("vnd.pgrst.object");
      const tables: Record<string, unknown[]> = {
        client_community_profiles: [{ display_name: name }],
        exercise_library: [],
        client_workout_logs: [0, 1].map((index) => ({ id: `${name}-${index}`, session_id: "s1", workout_session_id: "s1", set_id: null,
          entry_date: today, workout_title: "Push", exercise_name: "Barbell Bench Press", exercise_order: 0, set_number: index + 1,
          set_type: "working", reps: 8 + index, weight_used: people[name].lift, gruntr_exercise_id: null, gruntr_load_unit: "lb",
          gruntr_bodyweight: false, effort_scale: "rpe", effort_value: 8, notes: "SECRET_NOTE", gym_name: "SECRET_GYM", completed_at: `${today}T10:00:00Z` })),
        client_programs: [{ program_title: "Strong", coach_note_body: "SECRET_COACH", fitness_goal: "SECRET_GOAL",
          workouts: [{ title: "Day 1", focus: "SECRET_GOAL", notes: "SECRET_COACH", exercises: [{ name: "Squat", prescription: "3 x 8", instructions: ["SECRET_INSTRUCTIONS"] }] }] }],
        client_saved_workout_plans: [
          { title: "Mine", plan: { notes: "SECRET_NOTE", answers: "SECRET_ANSWER", exercises: [{ name: "Row", prescription: "3 x 10", instructions: "SECRET_INSTRUCTIONS" }] } },
          { title: "Quiz", plan: { source: "fitness-plan", questionnaire: "SECRET_ANSWER", workouts: [{ title: "SECRET_ANSWER" }] } }],
      };
      const rows = tables[request.params.table as string] ?? [];
      response.type("json").send(JSON.stringify(single ? rows[0] : rows));
    });
    upstream = fake.listen(0, "127.0.0.1");
    await new Promise((resolve) => upstream.once("listening", resolve));
    upstreamBase = `http://127.0.0.1:${(upstream.address() as { port: number }).port}`;
    server = createApp(loadConfig({ ...env, SUPABASE_URL: upstreamBase, SUPABASE_AUTH_SERVER_URL: `${upstreamBase}/auth/v1` })).listen(0, "127.0.0.1");
    await new Promise((resolve) => server.once("listening", resolve));
    base = `http://127.0.0.1:${(server.address() as { port: number }).port}`;
  });
  afterAll(() => { server.close(); upstream.close(); });

  const authorize = (changes: Record<string, string> = {}, verifier = "v".repeat(43)) => {
    const query = new URLSearchParams({ response_type: "code", client_id: "claude", redirect_uri: claude, state: "app-state",
      code_challenge: s256(verifier), code_challenge_method: "S256", resource, ...changes });
    return fetch(`${base}/oauth/authorize?${query}`, { redirect: "manual" });
  };
  const token = (body: Record<string, string>) => fetch(`${base}/oauth/token`, { method: "POST", body: new URLSearchParams(body) });
  async function signIn(name: Name) {
    const start = await authorize();
    const to = new URL(start.headers.get("location")!);
    const cookie = start.headers.get("set-cookie")!.split(";")[0]!;
    const back = await fetch(`${base}/oauth/callback?${new URLSearchParams({ code: `code-${name}-${randomBytes(4).toString("hex")}`, state: to.searchParams.get("state")! })}`,
      { redirect: "manual", headers: { cookie } });
    const landed = new URL(back.headers.get("location")!);
    const code = landed.searchParams.get("code")!;
    const body = { grant_type: "authorization_code", code, client_id: "claude", redirect_uri: claude, code_verifier: "v".repeat(43) };
    const response = await token(body);
    return { to, landed, body, tokens: await response.json() as { access_token: string; refresh_token: string } };
  }
  async function connect(accessToken: string) {
    const client = new Client({ name: "test", version: "1" });
    await client.connect(new StreamableHTTPClientTransport(new URL(`${base}/gruntr`),
      { requestInit: { headers: { authorization: `Bearer ${accessToken}` } } }));
    return client;
  }

  it("is switched off unless it is fully configured", async () => {
    const plain = { PUBLIC_BASE_URL: env.PUBLIC_BASE_URL, SUPABASE_URL: upstreamBase, SUPABASE_AUTH_SERVER_URL: upstreamBase, SUPABASE_PUBLISHABLE_KEY: env.SUPABASE_PUBLISHABLE_KEY };
    expect(loadConfig(plain).member).toBeNull();
    expect(() => loadConfig({ ...plain, MEMBER_BASE_URL: env.MEMBER_BASE_URL })).toThrow(/member connection/);
  });

  it("never gives the app a Supabase token, and its token opens nothing but the member tools", async () => {
    const { to, landed, tokens } = await signIn("alice");
    expect(to.origin + to.pathname).toBe(`${upstreamBase}/auth/v1/oauth/authorize`);
    expect(to.searchParams.get("client_id")).toBe(env.MEMBER_CLAUDE_CLIENT_ID);
    expect(landed.origin + landed.pathname).toBe(claude);
    expect(landed.searchParams.get("iss")).toBe(env.MEMBER_BASE_URL);
    expect(landed.searchParams.get("state")).toBe("app-state");
    expect(JSON.stringify(tokens)).not.toContain("supabase-alice");
    const post = (path: string, bearer: string) => fetch(`${base}${path}`, { method: "POST", body: JSON.stringify({ jsonrpc: "2.0", id: 1, method: "tools/list" }),
      headers: { "content-type": "application/json", accept: "application/json, text/event-stream", authorization: `Bearer ${bearer}` } });
    expect((await post("/client/mcp", tokens.access_token)).status).toBe(401);
    expect((await post("/mcp", tokens.access_token)).status).toBe(401);
    expect((await post("/gruntr", tokens.refresh_token)).status).toBe(401);
    const raw = await post("/gruntr", "supabase-alice");
    expect(raw.status).toBe(401);
    expect(raw.headers.get("www-authenticate")).toContain('scope="email"');
    expect((await post("/client/mcp", "x")).headers.get("www-authenticate")).toContain('scope="openid email profile"');
    expect(raw.headers.get("www-authenticate")).toContain("https://mcp.gruntr.app/.well-known/oauth-protected-resource/gruntr");
  });

  it("offers only look-only tools, returns only the member's own rows, and leaks no private field", async () => {
    upstreamCalls.length = 0;
    for (const name of ["alice", "bob"] as Name[]) {
      const other = name === "alice" ? "bob" : "alice";
      const client = await connect((await signIn(name)).tokens.access_token);
      const { tools } = await client.listTools();
      expect(tools).toHaveLength(5);
      expect(tools.every((tool) => tool.title && tool.annotations?.readOnlyHint === true && tool.annotations.destructiveHint === false && tool._meta?.securitySchemes)).toBe(true);
      const results = [];
      for (const tool of tools) {
        const result = await client.callTool({ name: tool.name, arguments: tool.name === "get_exercise_history" ? { exercise: "Barbell Bench Press" } : {} });
        expect(result.isError, `${tool.name}: ${JSON.stringify(result.content)}`).toBeFalsy();
        results.push(result);
      }
      const all = JSON.stringify(results);
      expect(all).toContain(String(people[name].lift));
      expect(all).toContain(`${name[0]}***@example.test`);
      expect(all).toContain("Squat"); expect(all).toContain("Row");
      for (const hidden of [...secrets, people[name].email, people[name].id, people[other].email, String(people[other].lift)]) expect(all).not.toContain(hidden);
      await client.close();
    }
    expect(upstreamCalls.length).toBeGreaterThan(0);
    expect(upstreamCalls.every((call) => call.method === "GET")).toBe(true);
    const logs = upstreamCalls.filter((call) => call.url.includes("client_workout_logs")).map((call) => decodeURIComponent(call.url));
    expect(logs.every((url) => /client_email=eq\.(alice|bob)@example\.test/.test(url))).toBe(true);
  });

  it("stops working as soon as the member disconnects", async () => {
    const { tokens } = await signIn("alice");
    live.delete("alice");
    await expect(connect(tokens.access_token)).rejects.toThrow();
    const refreshed = await token({ grant_type: "refresh_token", refresh_token: tokens.refresh_token, client_id: "claude" });
    expect(refreshed.status).toBe(400);
    expect(await refreshed.json()).toMatchObject({ error: "invalid_grant" });
  });

  it("refreshes a live connection", async () => {
    const { tokens } = await signIn("alice");
    expect((await token({ grant_type: "refresh_token", refresh_token: tokens.refresh_token, client_id: "claude" })).status).toBe(200);
    expect((await token({ grant_type: "refresh_token", refresh_token: tokens.refresh_token, client_id: "chatgpt" })).status).toBe(400);
  });

  it("refuses look-alike apps, other servers, stolen codes and replays", async () => {
    const register = (redirect_uris: string[]) => fetch(`${base}/oauth/register`, { method: "POST", headers: { "content-type": "application/json" }, body: JSON.stringify({ client_name: "Claude", redirect_uris }) });
    expect((await register(["https://evil.example/cb"])).status).toBe(400);
    expect((await register([claude, "https://evil.example/cb"])).status).toBe(400);
    expect((await register(["https://chatgpt.com.evil.example/connector/oauth/x"])).status).toBe(400);
    expect(await (await register(["https://chatgpt.com/connector/oauth/abc_123"])).json()).toMatchObject({ client_id: "chatgpt" });
    const asChatGpt = await authorize({ client_id: "chatgpt", redirect_uri: "https://chatgpt.com/connector_platform_oauth_redirect" });
    expect(new URL(asChatGpt.headers.get("location")!).searchParams.get("client_id")).toBe(env.MEMBER_CHATGPT_CLIENT_ID);
    const evil = await authorize({ redirect_uri: "https://evil.example/cb" });
    expect(evil.status).toBe(400); expect(evil.headers.get("location")).toBeNull();
    for (const change of [{ resource: "https://evil.example/mcp" }, { code_challenge_method: "plain" }] as Record<string, string>[]) {
      expect((await authorize(change)).headers.get("location")).toMatch(/^https:\/\/claude\.ai\/.*error=/);
    }
    const started = await authorize();
    const state = new URL(started.headers.get("location")!).searchParams.get("state")!;
    expect((await fetch(`${base}/oauth/callback?${new URLSearchParams({ code: "code-bob-1", state })}`, { redirect: "manual" })).status).toBe(400);
    const { body } = await signIn("bob");
    expect((await token(body)).status).toBe(400);
    expect((await token({ ...body, code_verifier: "x".repeat(43) })).status).toBe(400);
  });

  it("rejects changed, expired or wrong-purpose tokens", () => {
    const sealer = new TokenSealer(randomBytes(32));
    const sealed = sealer.seal("access", { token: "t" }, 60);
    expect(sealer.open("access", sealed)).toEqual({ token: "t" });
    expect(sealer.open("refresh", sealed)).toBeNull();
    expect(sealer.open("access", `${sealed.slice(0, -4)}AAAA`)).toBeNull();
    expect(sealer.open("access", sealer.seal("access", { token: "t" }, -1))).toBeNull();
    expect(new TokenSealer(randomBytes(32)).open("access", sealed)).toBeNull();
  });
});
