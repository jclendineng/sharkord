import { ActivityLogType } from '@sharkord/shared';
import { db } from '../db';
import { activityLog } from '../db/schema';
import { enqueueActivityLog } from '../queues/activity-log';

// empties the log and leaves one entry saying who did it, so a cleared log is never mistaken
// for a quiet one
const clearActivityLog = async (userId: number) => {
  await db.delete(activityLog);

  enqueueActivityLog({ type: ActivityLogType.ACTIVITY_LOG_CLEARED, userId });
};

export { clearActivityLog };
