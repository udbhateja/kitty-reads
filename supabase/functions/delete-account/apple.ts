// Sign in with Apple's token revoke (ticket 11.8). Apple's rule: deleting an account that used
// Sign in with Apple must also revoke its token. The app asks the person to confirm with Apple
// at delete time, which gives a fresh one-time code. We swap the code for Apple's tokens,
// check it is the same Apple Account, then revoke them.
//
// Uday adds three Supabase secrets (never in the repo, never printed):
//   APPLE_TEAM_ID      the Team ID of the Apple Developer account
//   APPLE_KEY_ID       the Key ID of a key with "Sign in with Apple" turned on
//   APPLE_PRIVATE_KEY  that key's .p8 file, the whole text

import { HttpError } from "../_shared/server.ts";

/** The app's bundle ID. Native Sign in with Apple uses it as the client ID. Not a secret. */
export const APPLE_CLIENT_ID = "app.kittyreads.bookclub";
const APPLE = "https://appleid.apple.com";

/** Swaps the code for tokens, checks the Apple Account, and revokes them. Throws when any step fails. */
export async function revokeAppleToken(code: string, appleUserId: string): Promise<void> {
  const secret = await clientSecret();

  const tokenReply = await fetch(`${APPLE}/auth/token`, {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      client_id: APPLE_CLIENT_ID,
      client_secret: secret,
      code,
      grant_type: "authorization_code",
    }),
  });
  if (!tokenReply.ok) {
    // Apple's error is a word like "invalid_grant", never a token.
    const error = await tokenReply.json().catch(() => ({}));
    console.warn(JSON.stringify({ name: "apple_token", status: tokenReply.status, error: error?.error }));
    throw new HttpError(400, "apple_failed");
  }
  const tokens = await tokenReply.json();

  // The token came straight from Apple over HTTPS, so reading it is enough. The code could be
  // from another Apple Account signed in on the phone: then this account's token isn't the one we got.
  if (tokenSubject(tokens.id_token) !== appleUserId) throw new HttpError(403, "wrong_apple_account");

  const token = tokens.refresh_token ?? tokens.access_token;
  if (typeof token !== "string" || !token) throw new HttpError(502, "apple_failed");
  const revokeReply = await fetch(`${APPLE}/auth/revoke`, {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      client_id: APPLE_CLIENT_ID,
      client_secret: secret,
      token,
      token_type_hint: tokens.refresh_token ? "refresh_token" : "access_token",
    }),
  });
  if (!revokeReply.ok) {
    console.warn(JSON.stringify({ name: "apple_revoke", status: revokeReply.status }));
    throw new HttpError(502, "apple_failed");
  }
}

/** The Apple user ID ("sub") in Apple's id_token, or null. */
export function tokenSubject(idToken: unknown): string | null {
  if (typeof idToken !== "string") return null;
  const payload = idToken.split(".")[1];
  if (!payload) return null;
  try {
    const claims = JSON.parse(new TextDecoder().decode(base64UrlDecode(payload)));
    return typeof claims.sub === "string" ? claims.sub : null;
  } catch {
    return null;
  }
}

/** Apple's client secret: a short JWT signed with our key (ES256). */
export async function clientSecret(now = Date.now()): Promise<string> {
  const teamId = Deno.env.get("APPLE_TEAM_ID");
  const keyId = Deno.env.get("APPLE_KEY_ID");
  const privateKey = Deno.env.get("APPLE_PRIVATE_KEY");
  if (!teamId || !keyId || !privateKey) throw new Error("The Apple secrets are missing");

  const seconds = Math.floor(now / 1000);
  const header = { alg: "ES256", kid: keyId };
  const claims = { iss: teamId, iat: seconds, exp: seconds + 300, aud: APPLE, sub: APPLE_CLIENT_ID };
  const unsigned = `${base64UrlJson(header)}.${base64UrlJson(claims)}`;

  const key = await crypto.subtle.importKey(
    "pkcs8",
    pemBytes(privateKey),
    { name: "ECDSA", namedCurve: "P-256" },
    false,
    ["sign"],
  );
  // WebCrypto gives r and s side by side, which is what a JWT wants.
  const signature = await crypto.subtle.sign(
    { name: "ECDSA", hash: "SHA-256" },
    key,
    new TextEncoder().encode(unsigned),
  );
  return `${unsigned}.${base64Url(new Uint8Array(signature))}`;
}

/** The .p8 file's text, with or without its BEGIN and END lines, as bytes. */
function pemBytes(pem: string): Uint8Array {
  const body = pem.replace(/-----(BEGIN|END) PRIVATE KEY-----/g, "").replace(/\\n/g, "").replace(/\s+/g, "");
  return Uint8Array.from(atob(body), (c) => c.charCodeAt(0));
}

function base64UrlJson(value: unknown): string {
  return base64Url(new TextEncoder().encode(JSON.stringify(value)));
}

function base64Url(bytes: Uint8Array): string {
  let binary = "";
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

function base64UrlDecode(text: string): Uint8Array {
  const padded = text.replace(/-/g, "+").replace(/_/g, "/").padEnd(Math.ceil(text.length / 4) * 4, "=");
  return Uint8Array.from(atob(padded), (c) => c.charCodeAt(0));
}
