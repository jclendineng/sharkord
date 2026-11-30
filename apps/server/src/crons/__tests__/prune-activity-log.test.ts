import { ActivityLogType } from '@sharkord/shared';
import { afterEach, beforeEach, describe, expect, test } from 'bun:test';
import { tdb } from '../../__tests__/setup';
import { config } from '../../config';
import { activityLog } from '../../db/schema';
import { pruneActivityLog } from '../prune-activity-log';

const DAY_MS = 24 * 60 * 60 * 1000;
const NOW = 1_800_000_000_000;
const original = { ...config.activityLog };

const entry = (type: ActivityLogType, daysAgo: number) => ({
  userId: 1,
  type,
  details: {},
  createdAt: NOW - daysAgo * DAY_MS
});

const remaining = async () =>
  (
    await tdb
      .select({ type: activityLog.type, createdAt: activityLog.createdAt })
      .from(activityLog)
  ).map(({ type, createdAt }) => `${type}@${(NOW - createdAt) / DAY_MS}`);

beforeEach(async () => {
  await tdb.delete(activityLog).run();
});

afterEach(() => {
  Object.assign(config.activityLog, original);
});

describe('pruneActivityLog', () => {
  test('should drop joins and disconnects after 30 days and the rest after a year', async () => {
    await tdb
      .insert(activityLog)
      .values([
        entry(ActivityLogType.USER_JOINED, 29),
        entry(ActivityLogType.USER_JOINED, 31),
        entry(ActivityLogType.USER_LEFT, 31),
        entry(ActivityLogType.USER_BANNED, 31),
        entry(ActivityLogType.USER_BANNED, 364),
        entry(ActivityLogType.USER_BANNED, 366)
      ]);

    const deleted = await pruneActivityLog(NOW);

    expect(deleted).toBe(3);
    expect((await remaining()).sort()).toEqual(
      ['USER_BANNED@31', 'USER_BANNED@364', 'USER_JOINED@29'].sort()
    );
  });

  test('should keep a kind for good when its limit is 0', async () => {
    config.activityLog.keepDays = 0;
    config.activityLog.connectionsKeepDays = 0;

    await tdb
      .insert(activityLog)
      .values([
        entry(ActivityLogType.USER_JOINED, 3000),
        entry(ActivityLogType.USER_BANNED, 3000)
      ]);

    expect(await pruneActivityLog(NOW)).toBe(0);
    expect(await remaining()).toHaveLength(2);
  });

  test('should delete more than one batch', async () => {
    await tdb
      .insert(activityLog)
      .values(
        Array.from({ length: 5001 }, () =>
          entry(ActivityLogType.USER_JOINED, 40)
        )
      );

    expect(await pruneActivityLog(NOW)).toBe(5001);
    expect(await remaining()).toEqual([]);
  });
});
