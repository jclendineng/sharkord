import { and, inArray, lt, notInArray, type SQL } from 'drizzle-orm';
import { db } from '..';
import { activityLog } from '../schema';

// small batches keep each delete short, sqlite runs in the server's own process
const DELETE_BATCH_SIZE = 5000;

type TDeleteActivityLogOptions = {
  before: number;
  types?: string[];
  excludedTypes?: string[];
};

// deletes the entries older than before, in batches, and answers how many went
const deleteActivityLogBefore = async ({
  before,
  types,
  excludedTypes
}: TDeleteActivityLogOptions) => {
  const conditions: SQL[] = [lt(activityLog.createdAt, before)];

  if (types) conditions.push(inArray(activityLog.type, types));
  if (excludedTypes) {
    conditions.push(notInArray(activityLog.type, excludedTypes));
  }

  let deleted = 0;

  for (;;) {
    const batch = db
      .select({ id: activityLog.id })
      .from(activityLog)
      .where(and(...conditions))
      .limit(DELETE_BATCH_SIZE);

    const removed = await db
      .delete(activityLog)
      .where(inArray(activityLog.id, batch))
      .returning({ id: activityLog.id });

    deleted += removed.length;

    if (removed.length < DELETE_BATCH_SIZE) return deleted;
  }
};

export { deleteActivityLogBefore };
