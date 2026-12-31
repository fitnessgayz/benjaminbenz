import { z } from "zod/v4";

// The members' look-only connection. It stays off unless every value is set.
const memberSchema = z.object({
  MEMBER_BASE_URL: z.url({ protocol: /^https$/ }).transform((value) => new URL(value).origin),
  MEMBER_TOKEN_KEY: z.string().regex(/^[A-Za-z0-9+/]{43}=$/).transform((value) => Buffer.from(value, "base64")),
  MEMBER_CLAUDE_CLIENT_ID: z.uuid(),
  MEMBER_CLAUDE_CLIENT_SECRET: z.string().min(20),
  MEMBER_CHATGPT_CLIENT_ID: z.uuid(),
  MEMBER_CHATGPT_CLIENT_SECRET: z.string().min(20),
}).transform((value) => ({
  baseUrl: value.MEMBER_BASE_URL,
  resource: `${value.MEMBER_BASE_URL}/gruntr`,
  tokenKey: value.MEMBER_TOKEN_KEY,
  clients: {
    claude: { id: value.MEMBER_CLAUDE_CLIENT_ID, secret: value.MEMBER_CLAUDE_CLIENT_SECRET },
    chatgpt: { id: value.MEMBER_CHATGPT_CLIENT_ID, secret: value.MEMBER_CHATGPT_CLIENT_SECRET },
  },
}));

export type MemberConfig = z.infer<typeof memberSchema>;

const environmentSchema = z.object({
  PORT: z.coerce.number().int().min(1).max(65_535).default(3000),
  PUBLIC_BASE_URL: z.url().transform((value) => value.replace(/\/$/, "")),
  CLIENT_DASHBOARD_URL: z.url().refine((value) => {
    const url = new URL(value);
    const loopback = ["localhost", "127.0.0.1", "[::1]"].includes(url.hostname);
    return !url.username && !url.password && (url.protocol === "https:" || (url.protocol === "http:" && loopback));
  }).default("https://benjaminbenz.com/client-dashboard.html"),
  SUPABASE_URL: z.url().transform((value) => value.replace(/\/$/, "")),
  SUPABASE_PUBLISHABLE_KEY: z.string().min(20),
  SUPABASE_AUTH_SERVER_URL: z.url().transform((value) => value.replace(/\/$/, "")),
  OPENAI_APPS_CHALLENGE_TOKEN: z
    .string()
    .default("8RLIA207YSfsa7f_yYYTI5zb0vGhB-2YNBvI9d7Pz4U"),
  MEMBER_OPENAI_CHALLENGE_TOKEN: z.string().default(""),
  ADDITIONAL_ALLOWED_HOSTS: z
    .string()
    .default("")
    .transform((value) =>
      Array.from(
        new Set(
          value
            .split(",")
            .map((host) => host.trim().toLowerCase())
            .filter(Boolean),
        ),
      ),
    ),
});

export type AppConfig = z.infer<typeof environmentSchema> & { member: MemberConfig | null };

export function loadConfig(environment: NodeJS.ProcessEnv = process.env): AppConfig {
  const result = environmentSchema.safeParse(environment);
  if (!result.success) {
    const fields = result.error.issues.map((issue) => issue.path.join(".")).join(", ");
    throw new Error(`Invalid server configuration. Check: ${fields}`);
  }
  const memberValues = Object.keys(memberSchema.in.shape).filter((name) => environment[name]);
  if (!memberValues.length) return { ...result.data, member: null };
  const member = memberSchema.safeParse(environment);
  if (!member.success) {
    const fields = member.error.issues.map((issue) => issue.path.join(".")).join(", ");
    throw new Error(`Invalid member connection configuration. Check: ${fields}`);
  }
  return { ...result.data, member: member.data };
}
