import { eq } from 'drizzle-orm';
import { db } from '..';
import { sessions } from '../schema';

const deleteSession = async (sessionId: string) => {
  await db.delete(sessions).where(eq(sessions.id, sessionId));
};

export { deleteSession };
