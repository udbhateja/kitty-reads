// POST /functions/v1/delete-account
// "Delete my account" in Settings (ticket 11.8, App Store rule 5.1.1(v)).
// Deletes the caller's own account, and only theirs: the user comes from their login,
// never from the request.
//
// In:  { appleCode? } - for an Apple user, the one-time code from Apple's sheet just now,
//      so we can revoke the Apple token. A guest sends nothing.
// Out: { deleted: true }
//
// What goes (Uday, 28 Dec): the login, and with it (on delete cascade) the name, club memberships,
// progress, AI use counts and meetings. A club where they are the only member goes too.
// Their messages stay in the club chat, shown as "Neha (Deleted)", without the link to the account.
// Recaps stay with the club. See migration 20261228090000.
//
// Errors: 400 bad_apple_code (an Apple user sent no code), 400 apple_failed (Apple said no to the code),
// 403 wrong_apple_account (the code is from another Apple Account), 502 apple_failed.
// When Apple fails, nothing is deleted.

import { revokeAppleToken } from "./apple.ts";
import { HttpError, object, serveJson, serverAuthAdmin, serverRpc, text } from "../_shared/server.ts";

serveJson(async (input, userId) => {
  const body = input === null ? {} : object(input, "body");

  const user = await readUser(userId);
  const apple = appleUserId(user);
  if (apple) {
    // First, while the account is whole: if Apple fails, the person can try again.
    await revokeAppleToken(text(body.appleCode, "apple_code", 2000), apple);
  }

  await serverRpc("delete_account_data", { for_user: userId });

  const reply = await serverAuthAdmin("DELETE", `users/${userId}`);
  // 404: already gone, for example after a second tap. That counts as deleted.
  if (!reply.ok && reply.status !== 404) throw new Error(`Deleting the login failed: ${reply.status}`);

  console.log(JSON.stringify({ name: "delete_account", apple: apple !== null }));
  return { deleted: true };
}, 5_000);

type AuthUser = { identities?: { provider?: string; provider_id?: string; id?: string; identity_data?: { sub?: string } }[] };

async function readUser(userId: string): Promise<AuthUser> {
  const reply = await serverAuthAdmin("GET", `users/${userId}`);
  if (!reply.ok) throw new Error(`Reading the user failed: ${reply.status}`);
  return await reply.json();
}

/** The Apple Account's user ID, when this user signed in with Apple or linked it. Null for a guest. */
export function appleUserId(user: AuthUser): string | null {
  const identity = user.identities?.find((one) => one.provider === "apple");
  if (!identity) return null;
  const id = identity.identity_data?.sub ?? identity.provider_id ?? identity.id;
  if (!id) throw new HttpError(500, "server_error");
  return id;
}
