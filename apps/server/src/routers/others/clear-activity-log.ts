import { Permission } from '@sharkord/shared';
import { config } from '../../config';
import { clearActivityLog } from '../../helpers/clear-activity-log';
import { protectedProcedure, rateLimitedProcedure } from '../../utils/trpc';

const clearActivityLogRoute = rateLimitedProcedure(protectedProcedure, {
  maxRequests: config.rateLimiters.dataExport.maxRequests,
  windowMs: config.rateLimiters.dataExport.windowMs,
  logLabel: 'clearActivityLog'
}).mutation(async ({ ctx }) => {
  // seeing the log alone isn't enough to wipe it
  await Promise.all([
    ctx.needsPermission(Permission.VIEW_ACTIVITY_LOG),
    ctx.needsPermission(Permission.MANAGE_SETTINGS)
  ]);

  await clearActivityLog(ctx.user.id);
});

export { clearActivityLogRoute };
