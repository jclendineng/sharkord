import {
  ActivityLogType,
  type TActivityLogDetailsMap,
  type TBlockedUpload
} from '@sharkord/shared';
import { desc, eq } from 'drizzle-orm';
import { db } from '..';
import { activityLog, users } from '../schema';

const BLOCKED_UPLOADS_SHOWN = 20;

const getRecentBlockedUploads = async (): Promise<TBlockedUpload[]> => {
  const rows = await db
    .select({
      id: activityLog.id,
      userId: activityLog.userId,
      userName: users.name,
      details: activityLog.details,
      createdAt: activityLog.createdAt
    })
    .from(activityLog)
    .leftJoin(users, eq(users.id, activityLog.userId))
    .where(eq(activityLog.type, ActivityLogType.BLOCKED_UPLOAD))
    .orderBy(desc(activityLog.createdAt))
    .limit(BLOCKED_UPLOADS_SHOWN);

  return rows.map(({ details, ...row }) => {
    const { fileName, signature } =
      details as TActivityLogDetailsMap[ActivityLogType.BLOCKED_UPLOAD];

    return { ...row, fileName, signature };
  });
};

export { getRecentBlockedUploads };
