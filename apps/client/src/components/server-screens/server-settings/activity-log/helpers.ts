import { ActivityLogType, type TActivityLogEntry } from '@sharkord/shared';

const ACTOR_TYPES = new Set<string>([
  ActivityLogType.USER_KICKED,
  ActivityLogType.USER_BANNED,
  ActivityLogType.USER_UNBANNED
]);

const KNOWN_TYPES = new Set<string>(Object.values(ActivityLogType));

// the wording key for an entry. a moderation entry with no one behind it was a plugin's doing,
// and a pin or a plugin switch reads differently turned off. a type this client doesn't know,
// from a newer server, gets the plain fallback
export const getEntryKey = ({ type, params }: TActivityLogEntry) => {
  if (!KNOWN_TYPES.has(type)) return 'unknown';

  if (ACTOR_TYPES.has(type) && !params.by) return `${type}_noActor`;

  if (params.pinned === false || params.enabled === false) return `${type}_off`;

  return type;
};
