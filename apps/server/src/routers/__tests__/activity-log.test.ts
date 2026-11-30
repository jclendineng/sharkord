import {
  ACTIVITY_LOG_PAGE_SIZE,
  ActivityLogType,
  Permission
} from '@sharkord/shared';
import { describe, expect, test } from 'bun:test';
import { eq } from 'drizzle-orm';
import { initTest } from '../../__tests__/helpers';
import { tdb } from '../../__tests__/setup';
import { activityLog, rolePermissions } from '../../db/schema';

// the grant migration (0080) runs before the seed, which writes its own role permissions, so
// what it grants on an existing server is not reachable here

type TRow = typeof activityLog.$inferInsert;

const row = (overrides: Partial<TRow>): TRow => ({
  userId: 1,
  type: ActivityLogType.USER_UPDATED_PASSWORD,
  details: {},
  ip: '203.0.113.7',
  createdAt: 1000,
  ...overrides
});

// user 2's role gets exactly these, so a test can hand it the log without the rest
const grantOnly = async (permissions: Permission[]) => {
  await tdb.delete(rolePermissions).where(eq(rolePermissions.roleId, 2)).run();

  await tdb.insert(rolePermissions).values(
    permissions.map((permission) => ({
      roleId: 2,
      permission,
      createdAt: Date.now()
    }))
  );
};

// signing in writes entries of its own, so the log is emptied after it and each test reads only
// what it inserts
const callerWithEmptyLog = async (userId: number) => {
  const { caller } = await initTest(userId);

  await Bun.sleep(20);
  await tdb.delete(activityLog).run();

  return caller;
};

describe('others.getActivityLog', () => {
  test('should list entries newest first with the names they point at', async () => {
    const caller = await callerWithEmptyLog(1);
    await tdb.insert(activityLog).values([
      row({ type: ActivityLogType.SERVER_STARTED, userId: null }),
      row({
        type: ActivityLogType.USER_KICKED,
        userId: 2,
        details: { reason: 'spam', kickedBy: 1 }
      }),
      row({
        type: ActivityLogType.UPDATED_CHANNEL,
        details: { channelId: 1, values: { name: 'renamed', topic: 'x' } }
      })
    ]);

    const { entries, nextCursor } = await caller.others.getActivityLog({});

    expect(nextCursor).toBeNull();
    expect(entries.map(({ type }) => type)).toEqual([
      ActivityLogType.UPDATED_CHANNEL,
      ActivityLogType.USER_KICKED,
      ActivityLogType.SERVER_STARTED
    ]);
    expect(entries[0]!.params).toEqual({
      name: 'General',
      fields: 'name, topic'
    });
    expect(entries[1]).toMatchObject({
      userId: 2,
      userName: 'Test User',
      ip: '203.0.113.7',
      params: { by: 'Test Owner', reason: 'spam' }
    });
    expect(entries[2]).toMatchObject({ userId: null, userName: null });
  });

  test('should keep plugin arguments, invite codes and setting values out', async () => {
    const caller = await callerWithEmptyLog(1);
    await tdb.insert(activityLog).values([
      row({
        type: ActivityLogType.EXECUTED_PLUGIN_COMMAND,
        details: {
          pluginId: 'weather',
          commandName: 'forecast',
          args: { token: 'secret-arg' }
        }
      }),
      row({
        type: ActivityLogType.CREATED_INVITE,
        details: { code: 'secret-code', maxUses: 1, expiresAt: null }
      }),
      row({
        type: ActivityLogType.EDIT_SERVER_SETTINGS,
        details: { values: { name: 'secret-value' } }
      })
    ]);

    const { entries } = await caller.others.getActivityLog({});
    const sent = JSON.stringify(entries);

    expect(sent).not.toContain('secret');
    expect(entries.map(({ params }) => params)).toEqual([
      { fields: 'name' },
      {},
      { plugin: 'weather', name: 'forecast' }
    ]);
  });

  test('should give a null name for something deleted since', async () => {
    const caller = await callerWithEmptyLog(1);
    await tdb.insert(activityLog).values(
      row({
        type: ActivityLogType.UPDATED_CHANNEL_PERMISSIONS,
        details: { channelId: 999, targetRoleId: 999, permissions: [] }
      })
    );

    const { entries } = await caller.others.getActivityLog({});

    expect(entries[0]!.params).toEqual({ name: null, target: null });
  });

  test('should page with a cursor without skipping entries that share a time', async () => {
    const caller = await callerWithEmptyLog(1);

    // all written in the same millisecond, so the page edge falls inside a tie
    await tdb
      .insert(activityLog)
      .values(
        Array.from({ length: ACTIVITY_LOG_PAGE_SIZE + 5 }, () =>
          row({ createdAt: 5000 })
        )
      );

    const first = await caller.others.getActivityLog({});

    expect(first.entries).toHaveLength(ACTIVITY_LOG_PAGE_SIZE);
    expect(first.nextCursor).toBe(first.entries.at(-1)!.id);

    const second = await caller.others.getActivityLog({
      cursor: first.nextCursor!
    });
    const ids = [...first.entries, ...second.entries].map(({ id }) => id);

    expect(second.entries).toHaveLength(5);
    expect(second.nextCursor).toBeNull();
    expect(new Set(ids).size).toBe(ACTIVITY_LOG_PAGE_SIZE + 5);
  });

  test('should order by time, not by when an entry was written', async () => {
    const caller = await callerWithEmptyLog(1);

    await tdb
      .insert(activityLog)
      .values([
        row({ type: ActivityLogType.USER_CREATED, createdAt: 2000 }),
        row({ type: ActivityLogType.REORDERED_ROLES, createdAt: 1000 }),
        row({ type: ActivityLogType.SERVER_STARTED, createdAt: 3000 })
      ]);

    const { entries } = await caller.others.getActivityLog({});

    expect(entries.map(({ type }) => type)).toEqual([
      ActivityLogType.SERVER_STARTED,
      ActivityLogType.USER_CREATED,
      ActivityLogType.REORDERED_ROLES
    ]);
  });

  test('should return nothing after a cursor that no longer exists', async () => {
    const caller = await callerWithEmptyLog(1);

    await tdb.insert(activityLog).values(row({}));

    const { entries, nextCursor } = await caller.others.getActivityLog({
      cursor: 999_999
    });

    expect(entries).toEqual([]);
    expect(nextCursor).toBeNull();
  });

  test('should filter by category', async () => {
    const caller = await callerWithEmptyLog(1);
    await tdb.insert(activityLog).values([
      row({ type: ActivityLogType.USER_BANNED }),
      row({
        type: ActivityLogType.BLOCKED_UPLOAD,
        details: { fileName: 'a.zip', signature: 'Sig' }
      })
    ]);

    const { entries } = await caller.others.getActivityLog({
      category: 'uploads'
    });

    expect(entries.map(({ type }) => type)).toEqual([
      ActivityLogType.BLOCKED_UPLOAD
    ]);
  });

  test('should leave joins and disconnects out unless Members is picked', async () => {
    const caller = await callerWithEmptyLog(1);

    await tdb
      .insert(activityLog)
      .values([
        row({ type: ActivityLogType.USER_JOINED }),
        row({ type: ActivityLogType.USER_BANNED }),
        row({ type: ActivityLogType.USER_LEFT })
      ]);

    const everything = await caller.others.getActivityLog({});
    const members = await caller.others.getActivityLog({
      category: 'members'
    });

    expect(everything.entries.map(({ type }) => type)).toEqual([
      ActivityLogType.USER_BANNED
    ]);
    expect(members.entries.map(({ type }) => type)).toEqual([
      ActivityLogType.USER_LEFT,
      ActivityLogType.USER_BANNED,
      ActivityLogType.USER_JOINED
    ]);
  });

  test('should filter by member', async () => {
    const caller = await callerWithEmptyLog(1);
    await tdb
      .insert(activityLog)
      .values([row({ userId: 1 }), row({ userId: 3 }), row({ userId: 3 })]);

    const { entries } = await caller.others.getActivityLog({ userId: 3 });

    expect(entries.map(({ userId }) => userId)).toEqual([3, 3]);
  });

  test('should refuse without VIEW_ACTIVITY_LOG', async () => {
    await grantOnly([Permission.MANAGE_SETTINGS]);
    const caller = await callerWithEmptyLog(2);

    await expect(caller.others.getActivityLog({})).rejects.toThrow(
      'Insufficient permissions'
    );
  });

  test('should hide addresses without VIEW_USER_SENSITIVE_DATA', async () => {
    const caller = await callerWithEmptyLog(2);
    await tdb.insert(activityLog).values(row({}));
    await grantOnly([Permission.VIEW_ACTIVITY_LOG]);

    const { entries } = await caller.others.getActivityLog({});

    expect(entries[0]!.ip).toBeNull();
  });

  test('should refuse a category it does not know', async () => {
    const caller = await callerWithEmptyLog(1);

    await expect(
      caller.others.getActivityLog({ category: 'nope' as 'uploads' })
    ).rejects.toThrow('Invalid option');
  });

  test('should refuse a cursor or member id below one', async () => {
    const caller = await callerWithEmptyLog(1);

    await expect(caller.others.getActivityLog({ cursor: 0 })).rejects.toThrow(
      'Too small'
    );
    await expect(caller.others.getActivityLog({ userId: -1 })).rejects.toThrow(
      'Too small'
    );
  });
});

describe('others.clearActivityLog', () => {
  test('should empty the log and leave one entry saying who cleared it', async () => {
    const caller = await callerWithEmptyLog(1);

    await tdb
      .insert(activityLog)
      .values([row({ type: ActivityLogType.USER_BANNED }), row({})]);

    await caller.others.clearActivityLog();
    await Bun.sleep(20);

    const left = await tdb
      .select({ type: activityLog.type, userId: activityLog.userId })
      .from(activityLog);

    expect(left).toEqual([
      { type: ActivityLogType.ACTIVITY_LOG_CLEARED, userId: 1 }
    ]);
  });

  test('should refuse with only VIEW_ACTIVITY_LOG', async () => {
    await grantOnly([Permission.VIEW_ACTIVITY_LOG]);
    const caller = await callerWithEmptyLog(2);

    await tdb.insert(activityLog).values(row({}));

    await expect(caller.others.clearActivityLog()).rejects.toThrow(
      'Insufficient permissions'
    );
    expect(await tdb.select().from(activityLog)).toHaveLength(1);
  });

  test('should refuse with only MANAGE_SETTINGS', async () => {
    await grantOnly([Permission.MANAGE_SETTINGS]);
    const caller = await callerWithEmptyLog(2);

    await tdb.insert(activityLog).values(row({}));

    await expect(caller.others.clearActivityLog()).rejects.toThrow(
      'Insufficient permissions'
    );
    expect(await tdb.select().from(activityLog)).toHaveLength(1);
  });
});
