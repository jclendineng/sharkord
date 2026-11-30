import {
  ActivityLogType,
  type TActivityLogDetailsMap,
  type TBlockedUpload
} from '@sharkord/shared';
import {
  and,
  desc,
  eq,
  inArray,
  lt,
  notInArray,
  or,
  type SQL
} from 'drizzle-orm';
import { db } from '..';
import { activityLog, categories, channels, roles, users } from '../schema';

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

type TActivityLogRow = {
  id: number;
  type: string;
  createdAt: number;
  userId: number | null;
  userName: string | null;
  ip: string | null;
  details: unknown;
};

type TActivityLogPageInput = {
  limit: number;
  cursor?: number;
  types?: string[];
  excludedTypes?: string[];
  userId?: number;
};

// newest first by time, with the id breaking ties between entries written in the same
// millisecond, which is the order the (user, time) and (time) indexes already hold. the cursor is
// the last entry's id, and its time is looked up here so a page edge never skips a tie
const getActivityLogPage = async ({
  limit,
  cursor,
  types,
  excludedTypes,
  userId
}: TActivityLogPageInput) => {
  const conditions: SQL[] = [];

  if (cursor) {
    const after = await db
      .select({ createdAt: activityLog.createdAt })
      .from(activityLog)
      .where(eq(activityLog.id, cursor))
      .limit(1)
      .get();

    if (!after) return { rows: [], hasMore: false };

    conditions.push(
      or(
        lt(activityLog.createdAt, after.createdAt),
        and(
          eq(activityLog.createdAt, after.createdAt),
          lt(activityLog.id, cursor)
        )
      )!
    );
  }

  if (types) conditions.push(inArray(activityLog.type, types));
  if (excludedTypes) {
    conditions.push(notInArray(activityLog.type, excludedTypes));
  }
  if (userId) conditions.push(eq(activityLog.userId, userId));

  const rows: TActivityLogRow[] = await db
    .select({
      id: activityLog.id,
      type: activityLog.type,
      createdAt: activityLog.createdAt,
      userId: activityLog.userId,
      userName: users.name,
      ip: activityLog.ip,
      details: activityLog.details
    })
    .from(activityLog)
    .leftJoin(users, eq(users.id, activityLog.userId))
    .where(and(...conditions))
    .orderBy(desc(activityLog.createdAt), desc(activityLog.id))
    .limit(limit + 1);

  const hasMore = rows.length > limit;

  return { rows: hasMore ? rows.slice(0, limit) : rows, hasMore };
};

type TNameIds = {
  userIds: number[];
  roleIds: number[];
  channelIds: number[];
  categoryIds: number[];
};

const toMap = (rows: { id: number; name: string }[]) =>
  new Map(rows.map(({ id, name }) => [id, name]));

const selectNames = async <
  T extends typeof users | typeof roles | typeof channels | typeof categories
>(
  table: T,
  ids: number[]
) => {
  if (ids.length === 0) return new Map<number, string>();

  const rows = await db
    .select({ id: table.id, name: table.name })
    .from(table)
    .where(inArray(table.id, ids));

  return toMap(rows);
};

// the current names of everything a page of entries points at, in one query per table
const getActivityLogNames = async ({
  userIds,
  roleIds,
  channelIds,
  categoryIds
}: TNameIds) => {
  const [userNames, roleNames, channelNames, categoryNames] = await Promise.all(
    [
      selectNames(users, userIds),
      selectNames(roles, roleIds),
      selectNames(channels, channelIds),
      selectNames(categories, categoryIds)
    ]
  );

  return { userNames, roleNames, channelNames, categoryNames };
};

export {
  getActivityLogNames,
  getActivityLogPage,
  getRecentBlockedUploads,
  type TActivityLogRow
};
