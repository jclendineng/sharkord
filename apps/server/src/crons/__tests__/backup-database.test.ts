import { Database } from 'bun:sqlite';
import { describe, expect, test } from 'bun:test';
import { count } from 'drizzle-orm';
import fs from 'fs/promises';
import os from 'os';
import path from 'path';
import { db } from '../../db';
import { users } from '../../db/schema';
import { backupDatabaseDaily, DAILY_SUFFIX } from '../backup-database';

const withTempDir = async (run: (dir: string) => Promise<void>) => {
  const dir = await fs.mkdtemp(path.join(os.tmpdir(), 'sharkord-backups-'));

  try {
    await run(dir);
  } finally {
    await fs.rm(dir, { recursive: true, force: true });
  }
};

describe('backupDatabaseDaily', () => {
  test('should write a copy that opens with the seeded users in it', async () => {
    await withTempDir(async (dir) => {
      await backupDatabaseDaily({ dir, keep: 7, now: 1_000 });

      const copy = new Database(
        path.join(dir, `db.sqlite.1000${DAILY_SUFFIX}`),
        {
          readonly: true
        }
      );
      const [source] = await db.select({ count: count() }).from(users);
      const copied = copy
        .query<{ count: number }, []>('SELECT count(*) AS count FROM users')
        .get();

      copy.close();

      expect(copied?.count).toBe(source?.count);
      expect(copied?.count).toBeGreaterThan(0);
    });
  });

  test('should keep only the newest daily copies and leave other backups alone', async () => {
    await withTempDir(async (dir) => {
      const beforeMigration = 'db.sqlite.500.before-0078_user_blocks.sqlite';

      await fs.writeFile(path.join(dir, beforeMigration), 'kept');

      for (const now of [1_000, 2_000, 3_000]) {
        await backupDatabaseDaily({ dir, keep: 2, now });
      }

      const names = (await fs.readdir(dir)).sort();

      expect(names).toEqual([
        `db.sqlite.2000${DAILY_SUFFIX}`,
        `db.sqlite.3000${DAILY_SUFFIX}`,
        beforeMigration
      ]);
    });
  });

  test('should write nothing when daily backups are off', async () => {
    await withTempDir(async (dir) => {
      await backupDatabaseDaily({ dir, keep: 0, now: 1_000 });

      expect(await fs.readdir(dir)).toEqual([]);
    });
  });
});
