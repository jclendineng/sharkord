import { sql } from 'drizzle-orm';
import fs from 'fs/promises';
import path from 'path';
import { config } from '../config';
import { db } from '../db';
import { BACKUPS_PATH } from '../helpers/paths';
import { logger } from '../logger';

const DAILY_SUFFIX = '.daily.sqlite';

type TBackupDatabaseOptions = {
  dir?: string;
  keep?: number;
  now?: number;
};

// VACUUM INTO for the same reason as the pre-migration copy: with WAL the committed state is
// split across the database and its -wal, so a plain file copy can be torn. only the daily
// copies are pruned, the ones taken before a migration are kept until someone removes them
const backupDatabaseDaily = async ({
  dir = BACKUPS_PATH,
  keep = config.server.dailyBackups,
  now = Date.now()
}: TBackupDatabaseOptions = {}) => {
  if (keep <= 0) return;

  await fs.mkdir(dir, { recursive: true });

  const backupPath = path.join(dir, `db.sqlite.${now}${DAILY_SUFFIX}`);

  db.run(sql`VACUUM INTO ${backupPath}`);

  // the timestamps are all the same length, so name order is age order
  const daily = (await fs.readdir(dir))
    .filter((name) => name.endsWith(DAILY_SUFFIX))
    .sort();
  const expired = daily.slice(0, Math.max(0, daily.length - keep));

  await Promise.all(
    expired.map((name) => fs.rm(path.join(dir, name), { force: true }))
  );

  logger.info(
    `Database backed up to ${backupPath}, keeping the last ${keep} daily copies`
  );
};

export { backupDatabaseDaily, DAILY_SUFFIX };
