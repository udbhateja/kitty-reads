// Shared by our Edge Functions: errors, the sign-in check, daily limits and input checks.

// Daily limits: `user` is for one person, `app` is for everyone together.
// To change them, edit here and deploy all the functions again.
// Raise the `app` numbers before we submit.
export const LIMITS = {
  translate: { user: 50, app: 250 },
  ask: { user: 50, app: 250 },
  hear: { user: 50, app: 250 },
  speak: { user: 50, app: 100 }, // Lower, because reading aloud costs the most.
  recap: { user: 1, app: 5 }, // A meeting recap costs the most: ₹0.59 a minute of audio.
  // A picked line, put into the reader's language. `characters` is the longest line, the same
  // number as the app's `ServerLimits.translateLine`. Sarvam charges ₹2 per 1,000 characters,
  // so the worst day is app x characters: about ₹90. Keep it under ₹100.
  translate_line: { user: 30, app: 150, characters: 300 },
  // One scanned PDF page read with Document AI (read-page). Sarvam charges ₹0.50 a page,
  // so the worst day is app x ₹0.50: ₹50. Keep it under ₹100.
  read_page: { user: 20, app: 100 },
  // A book's chapters from its contents (find-chapters, ticket 3.7), only when the app's rules
  // aren't sure. A Gutenberg book's answer is kept, so it is asked once for everyone. `entries`
  // is the most contents entries one call takes; `printed` is the longest printed "Contents"
  // page it takes. Sarvam 105B charges ₹10 per million tokens in and ₹25 out. A call is at most
  // about 53,000 tokens in (600 entries of up to 300 characters: about 50,000; the printed page:
  // about 3,000) and 12,000 out (find-chapters' MAX_REPLY_TOKENS), twice with the retry, so
  // about ₹1.66. The worst day is app x ₹1.66: about ₹98 with GST. Keep it under ₹100.
  find_chapters: { user: 5, app: 50, entries: 600, printed: 10_000 },
};

/** An error the app can read: { "error": code }. */
export class HttpError extends Error {
  readonly status: number;
  readonly code: string;

  constructor(status: number, code: string) {
    super(code);
    this.status = status;
    this.code = code;
  }
}

/** Runs one JSON endpoint. Only signed-in users (guests too) get in. */
export function serveJson(
  handler: (body: unknown, userId: string) => Promise<unknown>,
  maxBodyLength = 100_000,
) {
  serveRequest(async (req, userId) => handler(await readJson(req, maxBodyLength), userId));
}

/** Like serveJson, but the handler reads the request itself. The reply is still JSON. */
export function serveRequest(handler: (req: Request, userId: string) => Promise<unknown>) {
  Deno.serve(async (req) => {
    try {
      if (req.method !== "POST") throw new HttpError(405, "post_only");
      const userId = await signedInUser(req);
      return Response.json(await handler(req, userId));
    } catch (error) {
      if (error instanceof HttpError) {
        return Response.json({ error: error.code }, { status: error.status });
      }
      console.error("Unexpected error:", error instanceof Error ? error.message : error);
      return Response.json({ error: "server_error" }, { status: 500 });
    }
  });
}

export async function readJson(req: Request, maxLength: number): Promise<unknown> {
  const text = await req.text();
  if (text.length > maxLength) throw new HttpError(413, "too_long");
  try {
    return JSON.parse(text);
  } catch {
    throw new HttpError(400, "bad_json");
  }
}

// Supabase gives every function these keys. We never print them.
function supabaseKey(name: "SUPABASE_PUBLISHABLE_KEYS" | "SUPABASE_SECRET_KEYS"): string {
  const key = JSON.parse(Deno.env.get(name) ?? "{}").default;
  if (!key) throw new Error(`${name} has no default key`);
  return key;
}

async function signedInUser(req: Request): Promise<string> {
  const authorization = req.headers.get("Authorization");
  if (!authorization) throw new HttpError(401, "not_signed_in");
  const reply = await fetch(`${Deno.env.get("SUPABASE_URL")}/auth/v1/user`, {
    headers: { Authorization: authorization, apikey: supabaseKey("SUPABASE_PUBLISHABLE_KEYS") },
  });
  if (reply.status >= 500) throw new Error(`Sign-in check failed: ${reply.status}`);
  const user = reply.ok ? await reply.json() : null;
  if (!user?.id) throw new HttpError(401, "not_signed_in");
  return user.id;
}

/** Counts one AI use. Throws 429 with "user_limit" or "app_limit" when the day's limit is reached. */
export async function takeAIUse(userId: string, kind: keyof typeof LIMITS) {
  const result = await serverRpc("take_ai_use", {
    for_user: userId,
    use_kind: kind,
    user_limit: LIMITS[kind].user,
    app_limit: LIMITS[kind].app,
  });
  if (result !== "ok") throw new HttpError(429, result);
}

/** Reads rows with the server's key, which skips the access rules. `query` is PostgREST's: "table?select=...". */
export async function serverSelect(query: string): Promise<unknown[]> {
  const reply = await fetch(`${Deno.env.get("SUPABASE_URL")}/rest/v1/${query}`, {
    headers: { apikey: supabaseKey("SUPABASE_SECRET_KEYS") },
  });
  if (!reply.ok) throw new Error(`Reading ${query.split("?")[0]} failed: ${reply.status}`);
  return await reply.json();
}

/** Adds one row with the server's key, which skips the access rules. Gives the new row back. */
export async function serverInsert(table: string, row: Record<string, unknown>): Promise<unknown> {
  const reply = await fetch(`${Deno.env.get("SUPABASE_URL")}/rest/v1/${table}`, {
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      apikey: supabaseKey("SUPABASE_SECRET_KEYS"),
      Prefer: "return=representation",
    },
    body: JSON.stringify(row),
  });
  if (!reply.ok) throw new Error(`Adding to ${table} failed: ${reply.status}`);
  const rows = await reply.json();
  return Array.isArray(rows) ? rows[0] : rows;
}

/** Runs one of the database functions that only our server may run, and returns its result. */
export async function serverRpc(name: string, args: Record<string, unknown>): Promise<unknown> {
  const reply = await fetch(`${Deno.env.get("SUPABASE_URL")}/rest/v1/rpc/${name}`, {
    method: "POST",
    headers: { "Content-Type": "application/json", apikey: supabaseKey("SUPABASE_SECRET_KEYS") },
    body: JSON.stringify(args),
  });
  if (!reply.ok) throw new Error(`${name} failed: ${reply.status}`);
  const result = await reply.text();
  return result ? JSON.parse(result) : null;
}

/**
 * Calls Supabase Auth's admin API with the server's key, as supabase-js does.
 * `path` is after /auth/v1/admin/, like "users/<id>". Gives the reply back unread.
 */
export async function serverAuthAdmin(method: "GET" | "DELETE", path: string): Promise<Response> {
  const key = supabaseKey("SUPABASE_SECRET_KEYS");
  return await fetch(`${Deno.env.get("SUPABASE_URL")}/auth/v1/admin/${path}`, {
    method,
    headers: { apikey: key, Authorization: `Bearer ${key}` },
  });
}

// Input checks. Each one throws 400 with the name of the bad field.

export function object(value: unknown, name: string): Record<string, unknown> {
  if (typeof value !== "object" || value === null || Array.isArray(value)) {
    throw new HttpError(400, `bad_${name}`);
  }
  return value as Record<string, unknown>;
}

export function text(value: unknown, name: string, max: number): string {
  const trimmed = typeof value === "string" ? value.trim() : "";
  if (!trimmed || trimmed.length > max) throw new HttpError(400, `bad_${name}`);
  return trimmed;
}

export function chapterNumber(value: unknown, name: string): number {
  if (!Number.isInteger(value) || (value as number) < 1) throw new HttpError(400, `bad_${name}`);
  return value as number;
}

export function list(value: unknown, name: string, max: number): unknown[] {
  if (value === undefined || value === null) return [];
  if (!Array.isArray(value) || value.length > max) throw new HttpError(400, `bad_${name}`);
  return value;
}

/** Earlier messages in this chat, oldest first. */
export type ChatTurn = { from: "reader" | "member"; text: string };

export function chatHistory(value: unknown): ChatTurn[] {
  return list(value, "history", 6).map((item) => {
    const turn = object(item, "history");
    if (turn.from !== "reader" && turn.from !== "member") throw new HttpError(400, "bad_history");
    return { from: turn.from, text: text(turn.text, "history", 2000) };
  });
}
