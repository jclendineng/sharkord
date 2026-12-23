import {
  CHANNEL_RETENTION_MAX_DAYS,
  CHANNEL_RETENTION_MIN_DAYS,
  Permission
} from '@sharkord/shared';
import { z } from 'zod';
import {
  assertCanManageChannel,
  updateChannel,
  zChannelName,
  zChannelTopic
} from '../../helpers/channels';
import { protectedProcedure } from '../../utils/trpc';

const updateChannelRoute = protectedProcedure
  .input(
    z.object({
      channelId: z.number().min(1),
      name: zChannelName.min(2).optional(),
      topic: zChannelTopic.optional(),
      private: z.boolean().optional(),
      retentionDays: z
        .number()
        .int()
        .min(CHANNEL_RETENTION_MIN_DAYS)
        .max(CHANNEL_RETENTION_MAX_DAYS)
        .nullable()
        .optional()
    })
  )
  .mutation(async ({ ctx, input }) => {
    await ctx.needsPermission(Permission.MANAGE_CHANNELS);

    const { channelId, ...values } = input;

    await assertCanManageChannel(ctx, channelId, 'update');

    await updateChannel(channelId, values, ctx.user.id);
  });

export { updateChannelRoute };
