import { CronJob } from 'cron';
import { deleteExpiredMessages } from '../helpers/message-retention';
import { logger } from '../logger';
import { backupDatabaseDaily } from './backup-database';
import { cleanupFiles } from './cleanup-files';
import { moveAfkUsers } from './move-afk-users';
import { pruneActivityLog } from './prune-activity-log';
import { sweepStaleUploads } from './sweep-stale-uploads';

enum CRON_TIMES {
  EVERY_15_MINUTES = '*/15 * * * *',
  EVERY_HOUR = '0 * * * *',
  EVERY_30_SECONDS = '*/30 * * * * *',
  DAILY_AT_4 = '0 4 * * *'
}

const runDailyBackup = async () => {
  try {
    await backupDatabaseDaily();
  } catch (error) {
    logger.error('Daily database backup failed: %o', error);
  }
};

const runActivityLogPrune = async () => {
  try {
    await pruneActivityLog();
  } catch (error) {
    logger.error('Pruning the activity log failed: %o', error);
  }
};

const loadCrons = () => {
  logger.debug('Loading crons...');

  new CronJob(
    CRON_TIMES.EVERY_15_MINUTES,
    cleanupFiles,
    null,
    true,
    'Europe/Lisbon',
    null,
    true
  );

  new CronJob(
    CRON_TIMES.EVERY_15_MINUTES,
    sweepStaleUploads,
    null,
    true,
    'Europe/Lisbon',
    null,
    true
  );

  new CronJob(
    CRON_TIMES.EVERY_HOUR,
    deleteExpiredMessages,
    null,
    true,
    'Europe/Lisbon',
    null,
    false
  );

  new CronJob(
    CRON_TIMES.DAILY_AT_4,
    runDailyBackup,
    null,
    true,
    'Europe/Lisbon',
    null,
    false
  );

  new CronJob(
    CRON_TIMES.DAILY_AT_4,
    runActivityLogPrune,
    null,
    true,
    'Europe/Lisbon',
    null,
    true
  );

  new CronJob(
    CRON_TIMES.EVERY_30_SECONDS,
    moveAfkUsers,
    null,
    true,
    'Europe/Lisbon',
    null,
    false
  );
};

export { loadCrons };
