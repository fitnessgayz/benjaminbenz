const maxBodyBytes = 128 * 1024;
const digestPattern = /^[a-f0-9]{64}$/;
const encoder = new TextEncoder();

type RpcName = "studio_program_transfer_state" | "studio_program_transfer_apply";
type Rpc = (name: RpcName, parameters: Record<string, unknown>) => Promise<unknown>;

class RequestProblem extends Error {
  readonly status: number;
  readonly code: string;

  constructor(status: number, code: string, message: string) {
    super(message);
    this.status = status;
    this.code = code;
  }
}

export async function sha256Hex(value: string): Promise<string> {
  const digest = await crypto.subtle.digest("SHA-256", encoder.encode(value));
  return Array.from(new Uint8Array(digest), (byte) => byte.toString(16).padStart(2, "0")).join("");
}

function invalid(message: string): never {
  throw new RequestProblem(400, "invalid_request", message);
}

function object(value: unknown, field: string): Record<string, unknown> {
  if (!value || typeof value !== "object" || Array.isArray(value)) invalid(`${field} must be an object.`);
  return value as Record<string, unknown>;
}

function allowFields(value: Record<string, unknown>, allowed: string[], field: string) {
  if (Object.keys(value).some((key) => !allowed.includes(key))) invalid(`${field} includes unsupported fields.`);
}

function text(value: unknown, field: string, limit: number, optional = false): string {
  if (value === undefined && optional) return "";
  if (typeof value !== "string") invalid(`${field} must be text.`);
  const clean = value.trim();
  if ((!optional && !clean) || Array.from(clean).length > limit || /[\u0000-\u0008\u000b-\u001f\u007f]/u.test(clean)) {
    invalid(`${field} must contain ${optional ? "up to" : "1 to"} ${limit} characters.`);
  }
  return clean;
}

function integer(value: unknown, field: string, minimum: number, maximum: number): number {
  if (typeof value !== "number" || !Number.isInteger(value) || value < minimum || value > maximum) {
    invalid(`${field} must be an integer from ${minimum} to ${maximum}.`);
  }
  return value;
}

function list(value: unknown, field: string, maximum: number, minimum = 1): unknown[] {
  if (!Array.isArray(value) || value.length < minimum || value.length > maximum) {
    invalid(`${field} must contain ${minimum} to ${maximum} items.`);
  }
  return value;
}

function repsText(value: unknown, field: string): string {
  if (typeof value === "number") return String(integer(value, field, 1, 200));
  const range = object(value, field);
  allowFields(range, ["min", "max"], field);
  const minimum = integer(range.min, `${field}.min`, 1, 200);
  const maximum = integer(range.max, `${field}.max`, minimum, 200);
  return minimum === maximum ? String(minimum) : `${minimum}–${maximum}`;
}

function exercise(value: unknown, field: string, code: string) {
  const row = object(value, field);
  allowFields(row, ["name", "sets", "reps", "rest_seconds", "instructions"], field);
  const sets = integer(row.sets, `${field}.sets`, 1, 20);
  const reps = repsText(row.reps, `${field}.reps`);
  const rest = row.rest_seconds === undefined
    ? "" : `${integer(row.rest_seconds, `${field}.rest_seconds`, 0, 3600)} sec`;
  const instructions = row.instructions === undefined ? [] :
    list(row.instructions, `${field}.instructions`, 8, 0).map((line, index) =>
      text(line, `${field}.instructions[${index}]`, 280)
    );
  return { code, name: text(row.name, `${field}.name`, 100), prescription: `${sets} × ${reps}`, rest, instructions };
}

async function workout(value: unknown, index: number, programTitle: string) {
  const field = `workouts[${index}]`;
  const row = object(value, field);
  allowFields(row, ["title", "focus", "format", "exercises", "groups"], field);
  const title = text(row.title, `${field}.title`, 100);
  const focus = text(row.focus, `${field}.focus`, 240, true);
  const format = row.format ?? "single";
  if (format !== "single" && format !== "superset" && format !== "circuit") {
    invalid(`${field}.format must be single, superset, or circuit.`);
  }

  let exercises: ReturnType<typeof exercise>[];
  if (format === "single") {
    if (row.groups !== undefined) invalid(`${field} must use exercises for straight sets.`);
    exercises = list(row.exercises, `${field}.exercises`, 26).map((item, exerciseIndex) =>
      exercise(item, `${field}.exercises[${exerciseIndex}]`, `${String.fromCharCode(65 + exerciseIndex)}1`)
    );
  } else {
    if (row.exercises !== undefined) invalid(`${field} must use groups for supersets and circuits.`);
    exercises = list(row.groups, `${field}.groups`, 12).flatMap((group, groupIndex) => {
      const groupField = `${field}.groups[${groupIndex}]`;
      return list(group, groupField, format === "superset" ? 2 : 8).map((item, exerciseIndex) =>
        exercise(item, `${groupField}[${exerciseIndex}]`, `${String.fromCharCode(65 + groupIndex)}${exerciseIndex + 1}`)
      );
    });
    if (exercises.length > 26) invalid(`${field} must contain no more than 26 exercises.`);
  }

  const normalized = { title, focus, format, exercises };
  const digest = await sha256Hex(JSON.stringify([programTitle, index, normalized]));
  const uuid = `${digest.slice(0, 8)}-${digest.slice(8, 12)}-8${digest.slice(13, 16)}-8${digest.slice(17, 20)}-${digest.slice(20, 32)}`;
  return { id: uuid, ...normalized };
}

async function normalizeProgram(value: unknown) {
  const payload = object(value, "Program");
  allowFields(payload, ["title", "summary", "workouts"], "Program");
  const title = text(payload.title, "title", 120);
  const summary = text(payload.summary, "summary", 1500, true);
  const workouts = await Promise.all(list(payload.workouts, "workouts", 7).map((item, index) =>
    workout(item, index, title)
  ));
  return { title, summary, workouts };
}

async function readJson(request: Request): Promise<unknown> {
  if ((request.headers.get("content-type") ?? "").split(";")[0].trim().toLowerCase() !== "application/json") {
    throw new RequestProblem(415, "unsupported_media_type", "Send application/json.");
  }
  const oversized = () => new RequestProblem(413, "payload_too_large", "Program must be no larger than 128 KB.");
  if (Number(request.headers.get("content-length")) > maxBodyBytes) throw oversized();
  if (!request.body) invalid("Send a JSON program.");
  const reader = request.body.getReader();
  const decoder = new TextDecoder("utf-8", { fatal: true });
  let bytes = 0;
  let input = "";
  try {
    for (;;) {
      const { done, value } = await reader.read();
      if (done) break;
      bytes += value.byteLength;
      if (bytes > maxBodyBytes) {
        void reader.cancel().catch(() => {});
        throw oversized();
      }
      input += decoder.decode(value, { stream: true });
    }
    input += decoder.decode();
    return JSON.parse(input);
  } catch (error) {
    if (error instanceof RequestProblem) throw error;
    invalid("Send valid UTF-8 JSON.");
  } finally {
    reader.releaseLock();
  }
}

function json(body: unknown, status = 200, headers: Record<string, string> = {}) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json; charset=utf-8", "Cache-Control": "no-store", ...headers },
  });
}

function revisionOf(value: unknown): string {
  const revision = value && typeof value === "object" && "revision" in value ? value.revision : null;
  if (typeof revision !== "string" || !digestPattern.test(revision)) throw new Error("Invalid transfer response.");
  return revision;
}

const databaseProblems: Record<string, [number, string, string]> = {
  "28000": [401, "invalid_link", "The Studio key is invalid or revoked."],
  "P0002": [409, "client_unavailable", "The linked client does not currently have an eligible Trainer Program."],
  "40001": [412, "program_changed", "The program changed. Check the latest revision and confirm the transfer again."],
  "23505": [409, "idempotency_conflict", "This idempotency key was used for a different program."],
  "22023": [400, "invalid_request", "The program transfer parameters are invalid."],
};

export function createHandler(rpc: Rpc) {
  return async function handle(request: Request): Promise<Response> {
    try {
      if (request.method !== "GET" && request.method !== "POST") {
        return json({ error: "method_not_allowed", message: "Use GET or POST." }, 405, { Allow: "GET, POST" });
      }
      const match = request.headers.get("authorization")?.match(/^Bearer (gr_studio_[a-f0-9]{64})$/);
      if (!match) throw new RequestProblem(401, "invalid_link", "A valid Studio key is required.");
      const tokenHash = await sha256Hex(match[1]);

      if (request.method === "GET") {
        const revision = revisionOf(await rpc("studio_program_transfer_state", { p_token_hash: tokenHash }));
        return json({ revision }, 200, { ETag: `"${revision}"` });
      }

      const condition = request.headers.get("if-match");
      if (!condition) throw new RequestProblem(428, "revision_required", "Fetch the program revision and send it as If-Match.");
      const expectedRevision = condition.match(/^"([a-f0-9]{64})"$/)?.[1];
      if (!expectedRevision) invalid("If-Match must contain one quoted program revision.");
      const key = request.headers.get("idempotency-key");
      if (!key || !/^[A-Za-z0-9._-]{1,100}$/.test(key)) invalid("Send a valid Idempotency-Key.");

      const program = await normalizeProgram(await readJson(request));
      const result = await rpc("studio_program_transfer_apply", {
        p_token_hash: tokenHash,
        p_idempotency_key: key,
        p_expected_revision: expectedRevision,
        p_program: program,
      });
      const revision = revisionOf(result);
      const receipt = result as { assignment_id?: unknown; replayed?: unknown };
      if (typeof receipt.assignment_id !== "string" || typeof receipt.replayed !== "boolean") {
        throw new Error("Invalid transfer receipt.");
      }
      return json({ assignment_id: receipt.assignment_id, revision, replayed: receipt.replayed },
        receipt.replayed ? 200 : 201, { ETag: `"${revision}"` });
    } catch (error) {
      if (error instanceof RequestProblem) return json({ error: error.code, message: error.message }, error.status);
      const code = error && typeof error === "object" && "code" in error ? error.code : null;
      const problem = typeof code === "string" && Object.hasOwn(databaseProblems, code) ? databaseProblems[code] : null;
      if (problem) return json({ error: problem[1], message: problem[2] }, problem[0]);
      return json({ error: "service_unavailable", message: "Program transfer is temporarily unavailable." }, 503);
    }
  };
}
