import { ACTIVITY_LOG_HIDDEN_BY_DEFAULT } from '@sharkord/shared';
import { config } from '../config';
import { deleteActivityLogBefore } from '../db/mutations/activity-log';
import { logger } from '../logger';

const DAY_MS = 24 * 60 * 60 * 1000;

// joins and disconnects go after connectionsKeepDays, everything else after keepDays. 0 keeps
// that kind for good
const pruneActivityLog = async (now = Date.now()) => {
  const { keepDays, connectionsKeepDays } = config.activityLog;
  let deleted = 0;

  if (connectionsKeepDays > 0) {
    deleted += await deleteActivityLogBefore({
      before: now - connectionsKeepDays * DAY_MS,
      types: ACTIVITY_LOG_HIDDEN_BY_DEFAULT
    });
  }

  if (keepDays > 0) {
    deleted += await deleteActivityLogBefore({
      before: now - keepDays * DAY_MS,
      excludedTypes: ACTIVITY_LOG_HIDDEN_BY_DEFAULT
    });
  }

  if (deleted > 0) {
    logger.info('Removed %d old activity log entries', deleted);
  }

  return deleted;
};

export { pruneActivityLog };
