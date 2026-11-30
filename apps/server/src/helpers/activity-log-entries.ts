import { ActivityLogType, type TActivityLogEntry } from '@sharkord/shared';
import {
  getActivityLogNames,
  type TActivityLogRow
} from '../db/queries/activity-log';

type TParams = TActivityLogEntry['params'];
type TDetails = Record<string, unknown>;
type TNames = Awaited<ReturnType<typeof getActivityLogNames>>;

const asNumber = (value: unknown) =>
  typeof value === 'number' ? value : undefined;

const asText = (value: unknown) => (typeof value === 'string' ? value : null);

// the names of what changed, never the values: settings and channels can hold text nobody
// reading the log should see, and the names alone say what was done
const changedFields = (details: TDetails) => {
  const { values } = details;

  if (!values || typeof values !== 'object') return null;

  return Object.keys(values).join(', ') || null;
};

const collectIds = (rows: TActivityLogRow[]) => {
  const userIds = new Set<number>();
  const roleIds = new Set<number>();
  const channelIds = new Set<number>();
  const categoryIds = new Set<number>();

  for (const { details } of rows) {
    const d = (details ?? {}) as TDetails;

    for (const key of [
      'kickedBy',
      'bannedBy',
      'unbannedBy',
      'deletedBy',
      'targetUserId'
    ]) {
      const id = asNumber(d[key]);

      if (id) userIds.add(id);
    }

    for (const key of ['roleId', 'targetRoleId']) {
      const id = asNumber(d[key]);

      if (id) roleIds.add(id);
    }

    const channelId = asNumber(d.channelId);
    const categoryId = asNumber(d.categoryId);

    if (channelId) channelIds.add(channelId);
    if (categoryId) categoryIds.add(categoryId);
  }

  return {
    userIds: [...userIds],
    roleIds: [...roleIds],
    channelIds: [...channelIds],
    categoryIds: [...categoryIds]
  };
};

const toParams = (type: string, d: TDetails, names: TNames): TParams => {
  const user = (key: string) => {
    const id = asNumber(d[key]);

    return id ? (names.userNames.get(id) ?? null) : null;
  };
  const role = (key: string) => {
    const id = asNumber(d[key]);

    return id ? (names.roleNames.get(id) ?? null) : null;
  };
  const channel = () => {
    const id = asNumber(d.channelId);

    return id ? (names.channelNames.get(id) ?? null) : null;
  };
  const target = () => user('targetUserId') ?? role('targetRoleId');

  switch (type) {
    case ActivityLogType.EDIT_SERVER_SETTINGS:
      return { fields: changedFields(d) };
    case ActivityLogType.USER_KICKED:
      return { by: user('kickedBy'), reason: asText(d.reason) };
    case ActivityLogType.USER_BANNED:
      return { by: user('bannedBy'), reason: asText(d.reason) };
    case ActivityLogType.USER_UNBANNED:
      return { by: user('unbannedBy') };
    case ActivityLogType.USER_DELETED:
      return { by: user('deletedBy'), reason: asText(d.reason) };
    case ActivityLogType.CREATED_ROLE:
    case ActivityLogType.DELETED_ROLE:
      return { name: asText(d.roleName) };
    case ActivityLogType.UPDATED_ROLE:
      return { name: role('roleId'), fields: changedFields(d) };
    case ActivityLogType.UPDATED_DEFAULT_ROLE:
      return { from: asText(d.oldRoleName), to: asText(d.newRoleName) };
    case ActivityLogType.CREATED_CHANNEL:
    case ActivityLogType.DELETED_CHANNEL:
      return { name: asText(d.channelName) };
    case ActivityLogType.UPDATED_CHANNEL:
      return { name: channel(), fields: changedFields(d) };
    case ActivityLogType.UPDATED_CHANNEL_PERMISSIONS:
    case ActivityLogType.DELETED_CHANNEL_PERMISSIONS:
      return { name: channel(), target: target() };
    case ActivityLogType.TOGGLED_MESSAGE_PIN:
      return { name: channel(), pinned: d.pinned === true };
    case ActivityLogType.CREATED_CATEGORY:
    case ActivityLogType.DELETED_CATEGORY:
      return { name: asText(d.categoryName) };
    case ActivityLogType.UPDATED_CATEGORY: {
      const id = asNumber(d.categoryId);

      return {
        name: id ? (names.categoryNames.get(id) ?? null) : null,
        fields: changedFields(d)
      };
    }
    case ActivityLogType.CREATED_EMOJI:
    case ActivityLogType.DELETED_EMOJI:
    case ActivityLogType.CREATED_STICKER:
    case ActivityLogType.DELETED_STICKER:
    case ActivityLogType.CREATED_SOUND:
    case ActivityLogType.DELETED_SOUND:
      return { name: asText(d.name) };
    case ActivityLogType.UPDATED_EMOJI:
    case ActivityLogType.UPDATED_STICKER:
    case ActivityLogType.UPDATED_SOUND:
      return { from: asText(d.fromName), to: asText(d.toName) };
    case ActivityLogType.EXECUTED_PLUGIN_COMMAND:
      return { plugin: asText(d.pluginId), name: asText(d.commandName) };
    case ActivityLogType.EXECUTED_PLUGIN_ACTION:
      return { plugin: asText(d.pluginId), name: asText(d.actionName) };
    case ActivityLogType.PLUGIN_TOGGLED:
      return { plugin: asText(d.pluginId), enabled: d.enabled === true };
    case ActivityLogType.PLUGIN_INSTALLED:
    case ActivityLogType.PLUGIN_UPDATED:
      return { plugin: asText(d.pluginId), version: asText(d.version) };
    case ActivityLogType.PLUGIN_REMOVED:
      return { plugin: asText(d.pluginId) };
    case ActivityLogType.PLUGIN_SETTING_UPDATED:
      return { plugin: asText(d.pluginId), name: asText(d.key) };
    case ActivityLogType.PLUGIN_CAPABILITY_ACCESS_UPDATED:
      return {
        plugin: asText(d.pluginId),
        name: asText(d.capability),
        mode: asText(d.mode)
      };
    case ActivityLogType.PLUGIN_CAPABILITY_ACCESS_RESET:
      return { plugin: asText(d.pluginId), name: asText(d.capability) };
    case ActivityLogType.BLOCKED_UPLOAD:
      return { name: asText(d.fileName), signature: asText(d.signature) };
    default:
      // invites keep their codes to themselves, and the rest have nothing more to show
      return {};
  }
};

const toActivityLogEntries = async (
  rows: TActivityLogRow[],
  showIp: boolean
): Promise<TActivityLogEntry[]> => {
  const names = await getActivityLogNames(collectIds(rows));

  return rows.map(({ id, type, createdAt, userId, userName, ip, details }) => ({
    id,
    type,
    createdAt,
    userId,
    userName,
    ip: showIp ? ip : null,
    params: toParams(type, (details ?? {}) as TDetails, names)
  }));
};

export { toActivityLogEntries };
