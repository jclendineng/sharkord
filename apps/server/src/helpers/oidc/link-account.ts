import { DisconnectCode } from '@sharkord/shared';
import { and, eq, isNull, sql } from 'drizzle-orm';
import { db } from '../../db';
import {
  loginLinks,
  loginRequests,
  passwordResets,
  sessions,
  users,
  userTotp
} from '../../db/schema';
import { disconnectUser } from '../../utils/wss';

// anyone can sign up with an address that is not theirs, so once the provider vouches for its
// owner nothing the account could be entered with before is left: password, sessions, two-factor,
// reset links and qr sign ins already approved.
// does nothing to an account linked meanwhile, or a second callback would end the session the
// first one just made
const linkAccountToOidc = (
  userId: number,
  oidcSub: string,
  oidcIssuer: string,
  unusablePasswordHash: string
) => {
  const isLinked = db.transaction((tx) => {
    const linked = tx
      .update(users)
      .set({
        oidcSub,
        oidcIssuer,
        password: unusablePasswordHash,
        passwordSet: false,
        tokenVersion: sql`${users.tokenVersion} + 1`,
        updatedAt: Date.now()
      })
      .where(and(eq(users.id, userId), isNull(users.oidcSub)))
      .returning({ id: users.id })
      .get();

    if (!linked) return false;

    tx.delete(sessions).where(eq(sessions.userId, userId)).run();
    tx.delete(userTotp).where(eq(userTotp.userId, userId)).run();
    tx.delete(passwordResets).where(eq(passwordResets.userId, userId)).run();
    tx.delete(loginLinks).where(eq(loginLinks.userId, userId)).run();
    tx.delete(loginRequests).where(eq(loginRequests.userId, userId)).run();

    return true;
  });

  if (!isLinked) return;

  disconnectUser(
    userId,
    DisconnectCode.KICKED,
    'This account now signs in with single sign on'
  );
};

export { linkAccountToOidc };
