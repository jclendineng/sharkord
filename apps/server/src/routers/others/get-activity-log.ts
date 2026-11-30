import {
  ACTIVITY_LOG_CATEGORIES,
  ACTIVITY_LOG_HIDDEN_BY_DEFAULT,
  ACTIVITY_LOG_PAGE_SIZE,
  Permission,
  type TActivityLogCategory
} from '@sharkord/shared';
import z from 'zod';
import { getActivityLogPage } from '../../db/queries/activity-log';
import { toActivityLogEntries } from '../../helpers/activity-log-entries';
import { protectedProcedure } from '../../utils/trpc';

const categoryNames = Object.keys(ACTIVITY_LOG_CATEGORIES) as [
  TActivityLogCategory,
  ...TActivityLogCategory[]
];

const getActivityLogRoute = protectedProcedure
  .input(
    z.object({
      cursor: z.number().int().positive().optional(),
      category: z.enum(categoryNames).optional(),
      userId: z.number().int().positive().optional()
    })
  )
  .query(async ({ ctx, input }) => {
    await ctx.needsPermission(Permission.VIEW_ACTIVITY_LOG);

    const showIp = await ctx.hasPermission(Permission.VIEW_USER_SENSITIVE_DATA);
    const { rows, hasMore } = await getActivityLogPage({
      limit: ACTIVITY_LOG_PAGE_SIZE,
      cursor: input.cursor,
      types: input.category
        ? ACTIVITY_LOG_CATEGORIES[input.category]
        : undefined,
      excludedTypes: input.category
        ? undefined
        : ACTIVITY_LOG_HIDDEN_BY_DEFAULT,
      userId: input.userId
    });
    const entries = await toActivityLogEntries(rows, showIp);
    const last = entries[entries.length - 1];

    return { entries, nextCursor: hasMore && last ? last.id : null };
  });

export { getActivityLogRoute };
