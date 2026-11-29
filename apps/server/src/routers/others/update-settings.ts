import {
  ActivityLogType,
  AFK_TIMEOUT_MAX_SECONDS,
  AFK_TIMEOUT_MIN_SECONDS,
  ChannelType,
  Permission,
  SESSION_IDLE_MAX_DAYS,
  STORAGE_MAX_AVATAR_SIZE,
  STORAGE_MAX_BANNER_SIZE,
  STORAGE_MAX_FILE_SIZE,
  STORAGE_MAX_FILES_PER_MESSAGE,
  STORAGE_MAX_IMAGE_OPTIMIZATION_QUALITY,
  STORAGE_MIN_IMAGE_OPTIMIZATION_QUALITY,
  StorageOverflowAction
} from '@sharkord/shared';
import { eq } from 'drizzle-orm';
import { z } from 'zod';
import { db } from '../../db';
import { updateSettings } from '../../db/mutations/server';
import { publishSettings } from '../../db/publishers';
import { getSettings } from '../../db/queries/server';
import { channels } from '../../db/schema';
import { writeSettingsToConfigFile } from '../../helpers/config-file-sync';
import { pluginManager } from '../../plugins';
import { enqueueActivityLog } from '../../queues/activity-log';
import { invariant } from '../../utils/invariant';
import { protectedProcedure } from '../../utils/trpc';

const zStorageSettings = z.object({
  storageUploadEnabled: z.boolean().optional(),
  storageFileSharingInDirectMessages: z.boolean().optional(),
  storageQuota: z.number().min(0).optional(),
  storageUploadMaxFileSize: z
    .number()
    .min(0)
    .max(STORAGE_MAX_FILE_SIZE)
    .optional(),
  storageMaxAvatarSize: z
    .number()
    .min(0)
    .max(STORAGE_MAX_AVATAR_SIZE)
    .optional(),
  storageMaxBannerSize: z
    .number()
    .min(0)
    .max(STORAGE_MAX_BANNER_SIZE)
    .optional(),
  storageMaxFilesPerMessage: z
    .number()
    .int()
    .min(0)
    .max(STORAGE_MAX_FILES_PER_MESSAGE)
    .optional(),
  storageSpaceQuotaByUser: z.number().min(0).optional(),
  storageOverflowAction: z.enum(StorageOverflowAction).optional(),
  storageSignedUrlsTtlSeconds: z.number().int().min(0).optional(),
  storageImageOptimizationEnabled: z.boolean().optional(),
  storageImageOptimizationQuality: z
    .number()
    .int()
    .min(STORAGE_MIN_IMAGE_OPTIMIZATION_QUALITY)
    .max(STORAGE_MAX_IMAGE_OPTIMIZATION_QUALITY)
    .optional()
});

const zGeneralSettings = z.object({
  name: z.string().min(2).max(24).optional(),
  description: z.string().max(128).optional(),
  password: z.string().min(1).max(32).optional().nullable(),
  onlyAskForPasswordOnFirstJoin: z.boolean().optional(),
  allowNewUsers: z.boolean().optional(),
  directMessagesEnabled: z.boolean().optional(),
  enablePlugins: z.boolean().optional(),
  webRtcSimulcastEnabled: z.boolean().optional(),
  enableSearch: z.boolean().optional(),
  showWelcomeDialog: z.boolean().optional(),
  pushShowMessageContent: z.boolean().optional(),
  pushRelayEnabled: z.boolean().optional(),
  linkPreviewsPrivateNetwork: z.boolean().optional(),
  // where people send reports about the server or a message on it, shown in the apps
  reportEmail: z
    .email('Enter a valid email address.')
    .max(254)
    .nullable()
    .optional(),
  klipyApiKey: z.string().trim().min(1).max(200).nullable().optional(),
  freesoundApiKey: z.string().trim().min(1).max(200).nullable().optional(),
  afkChannelId: z.number().int().positive().nullable().optional(),
  sessionIdleDays: z
    .number()
    .int()
    .min(0)
    .max(SESSION_IDLE_MAX_DAYS)
    .optional(),
  afkTimeoutSeconds: z
    .number()
    .int()
    .min(AFK_TIMEOUT_MIN_SECONDS)
    .max(AFK_TIMEOUT_MAX_SECONDS)
    .optional()
});

const CONFIG_FILE_SETTING_KEYS = [
  'allowNewUsers',
  'klipyApiKey',
  'freesoundApiKey',
  'linkPreviewsPrivateNetwork',
  'pushRelayEnabled'
];

const STORAGE_SETTING_KEYS = Object.keys(zStorageSettings.shape);
const GENERAL_SETTING_KEYS = Object.keys(zGeneralSettings.shape);

const updateSettingsRoute = protectedProcedure
  .input(
    z.object({
      ...zGeneralSettings.shape,
      ...zStorageSettings.shape
    })
  )
  .mutation(async ({ input, ctx }) => {
    invariant(Object.keys(input).length > 0, {
      code: 'BAD_REQUEST',
      message: 'Nothing to update.'
    });

    const touchesStorage = STORAGE_SETTING_KEYS.some((key) => key in input);
    const touchesGeneral = GENERAL_SETTING_KEYS.some((key) => key in input);

    if (touchesStorage) {
      await ctx.needsPermission(Permission.MANAGE_STORAGE);
    }

    if (touchesGeneral) {
      await ctx.needsPermission(Permission.MANAGE_SETTINGS);
    }

    if (input.afkChannelId) {
      const afkChannel = await db
        .select({ type: channels.type, isDm: channels.isDm })
        .from(channels)
        .where(eq(channels.id, input.afkChannelId))
        .limit(1)
        .get();

      invariant(afkChannel?.type === ChannelType.VOICE && !afkChannel.isDm, {
        code: 'BAD_REQUEST',
        message: 'The AFK channel has to be a voice channel.'
      });
    }

    const { enablePlugins: oldEnablePlugins } = await getSettings();

    await updateSettings(input);

    if (
      input.enablePlugins !== undefined &&
      input.enablePlugins !== oldEnablePlugins
    ) {
      if (input.enablePlugins) {
        await pluginManager.loadPlugins();
      } else {
        await pluginManager.unloadPlugins();
      }

      // connected clients would otherwise keep rendering slots and commands of
      // plugins that are no longer running
      pluginManager.publishPlugins();
    }

    publishSettings();

    // the ones config.ini also holds are written back to it, so the file shows the change
    if (CONFIG_FILE_SETTING_KEYS.some((key) => key in input)) {
      await writeSettingsToConfigFile();
    }

    // secrets stay out of the log
    // eslint-disable-next-line @typescript-eslint/no-unused-vars
    const { password, klipyApiKey, freesoundApiKey, ...loggedValues } = input;

    enqueueActivityLog({
      type: ActivityLogType.EDIT_SERVER_SETTINGS,
      userId: ctx.userId,
      details: { values: loggedValues }
    });
  });

export { updateSettingsRoute };
