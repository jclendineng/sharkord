import {
  ActivityLogType,
  ChannelPermission,
  DEFAULT_LOCALE,
  DisconnectCode,
  getErrorMessage,
  OWNER_ROLE_ID,
  Permission,
  ServerEvents,
  UserStatus,
  type TConnectionParams
} from '@sharkord/shared';
import {
  applyWSSHandler,
  type CreateWSSContextFnOptions
} from '@trpc/server/adapters/ws';
import http from 'http';
import { WebSocket, WebSocketServer } from 'ws';
import {
  publishVoiceEvent,
  unpublishHiddenChannelFromUser
} from '../db/publishers';
import { channelUserCan } from '../db/queries/channels';
import { getUserRoles } from '../db/queries/roles';
import { getUserById, getUserByToken } from '../db/queries/users';
import { getWsInfo } from '../helpers/get-ws-info';
import { getTokenSessionId } from '../helpers/session-token';
import { logger } from '../logger';
import { eventBus } from '../plugins/event-bus';
import { enqueueActivityLog } from '../queues/activity-log';
import { appRouter } from '../routers';
import { VoiceRuntime } from '../runtimes/voice';
import { reportError } from './error-reporting';
import { invariant } from './invariant';
import { pubsub } from './pubsub';
import type { Context } from './trpc';

let wss: WebSocketServer | undefined;

const usersIpMap = new Map<number, string>();

const userSockets = new Map<number, Set<WebSocket>>();

type TPresence = 'online' | 'idle' | 'dnd' | 'invisible';

// the status each connected user picked, loaded when they join
const userPresence = new Map<number, TPresence>();

const PRESENCE_STATUS: Record<TPresence, UserStatus> = {
  online: UserStatus.ONLINE,
  idle: UserStatus.IDLE,
  dnd: UserStatus.DND,
  // invisible is offline to everyone else
  invisible: UserStatus.OFFLINE
};

const setUserPresence = (userId: number, presence: TPresence) => {
  userPresence.set(userId, presence);
};

// what everyone else sees: nothing but offline unless connected, then the status picked
const getUserStatus = (userId: number): UserStatus => {
  if (!userSockets.has(userId)) return UserStatus.OFFLINE;

  return PRESENCE_STATUS[userPresence.get(userId) ?? 'online'];
};

const trackUserSocket = (userId: number, ws: WebSocket) => {
  const sockets = userSockets.get(userId) ?? new Set<WebSocket>();

  sockets.add(ws);
  userSockets.set(userId, sockets);
};

const untrackUserSocket = (userId: number, ws: WebSocket) => {
  const sockets = userSockets.get(userId);

  if (!sockets) return;

  sockets.delete(ws);

  if (sockets.size === 0) userSockets.delete(userId);
};

const clearUserSocketsForTests = () => {
  userSockets.clear();
  userPresence.clear();
  usersIpMap.clear();
};

const getUserIp = (userId: number): string | undefined => {
  return usersIpMap.get(userId);
};

const disconnectUser = (
  userId: number,
  code: DisconnectCode,
  reason?: string
) => {
  userSockets.get(userId)?.forEach((socket) => socket.close(code, reason));
};

// one device signed out while the account's other sockets stay connected
const disconnectSessions = (
  userId: number,
  sessionIds: string[],
  code: DisconnectCode,
  reason?: string
) => {
  const ids = new Set(sessionIds);

  userSockets.get(userId)?.forEach((socket) => {
    if (socket.sessionId && ids.has(socket.sessionId)) {
      socket.close(code, reason);
    }
  });
};

const getOnlineUserIds = (): number[] => Array.from(userSockets.keys());

// every connection, signed in or not, told why it is closing so it reconnects at once
const closeAllSockets = (code: number, reason: string) => {
  wss?.clients.forEach((socket) => socket.close(code, reason));
};

// the user's socket that joined voice, if any is still open
const findVoiceSocket = (userId: number): WebSocket | undefined => {
  const sockets = userSockets.get(userId);

  if (!sockets) return undefined;

  return Array.from(sockets).find((socket) => socket.inVoice);
};

const getUserWsCount = (userId: number): number =>
  userSockets.get(userId)?.size ?? 0;

const createContext = async ({
  info,
  req,
  res: ws
}: CreateWSSContextFnOptions): Promise<Context> => {
  const { token } = info.connectionParams as TConnectionParams;

  const decodedUser = await getUserByToken(token);

  // trpc reports a failed context in a reply with no request id, which the web client drops,
  // so the handshake only ever saw a closed socket and retried a revoked token as a dropped
  // connection. the close code is what tells the client to sign in again
  if (!decodedUser) {
    ws?.close(DisconnectCode.UNAUTHORIZED, 'Invalid authentication token');
  }

  invariant(decodedUser, {
    code: 'UNAUTHORIZED',
    message: 'Invalid authentication token'
  });

  const sessionId = getTokenSessionId(token);

  if (ws) ws.sessionId = sessionId;

  const hasPermission = async (targetPermission: Permission | Permission[]) => {
    const user = await getUserById(decodedUser.id);

    if (!user) return false;

    const roles = await getUserRoles(user.id);

    const hasOwnerRole = roles.some((r) => r.id === OWNER_ROLE_ID);

    if (hasOwnerRole) return true; // owner always has all permissions

    const permissionsSet = new Set<Permission>();

    for (const role of roles) {
      for (const permission of role.permissions) {
        permissionsSet.add(permission);
      }
    }

    if (Array.isArray(targetPermission)) {
      return targetPermission.every((p) => permissionsSet.has(p));
    }

    return permissionsSet.has(targetPermission);
  };

  const hasChannelPermission = async (
    channelId: number,
    targetPermission: ChannelPermission
  ) => channelUserCan(channelId, decodedUser.id, targetPermission);

  const getOwnWs = () => ws;

  const getUserWs = (userId: number) => {
    if (!wss) return [];

    return Array.from(wss.clients).filter((client) => client.userId === userId);
  };

  const getStatusById = (userId: number) => getUserStatus(userId);

  const setWsUserId = (userId: number) => {
    if (!ws) return;

    ws.userId = userId;
    trackUserSocket(userId, ws);
  };

  const getConnectionInfo = () => getWsInfo(ws, req);

  const needsPermission = async (
    targetPermission: Permission | Permission[]
  ) => {
    invariant(await hasPermission(targetPermission), {
      code: 'FORBIDDEN',
      message: 'Insufficient permissions'
    });
  };

  const needsChannelPermission = async (
    channelId: number,
    targetPermission: ChannelPermission
  ) => {
    invariant(await hasChannelPermission(channelId, targetPermission), {
      code: 'FORBIDDEN',
      message: 'Insufficient channel permissions'
    });
  };

  const throwValidationError = (field: string, message: string) => {
    // this mimics the zod validation error format
    invariant(false, {
      code: 'BAD_REQUEST',
      message: JSON.stringify([
        {
          code: 'custom',
          path: [field],
          message
        }
      ])
    });
  };

  const saveUserIp = async (userId: number, ip: string) => {
    usersIpMap.set(userId, ip);
  };

  return {
    pubsub,
    token,
    user: decodedUser,
    authenticated: false,
    userId: decodedUser.id,
    sessionId,
    handshakeHash: undefined,
    currentVoiceChannelId: undefined,
    locale: DEFAULT_LOCALE,
    hasPermission,
    needsPermission,
    hasChannelPermission,
    needsChannelPermission,
    getOwnWs,
    getStatusById,
    setWsUserId,
    getUserWs,
    getConnectionInfo,
    throwValidationError,
    saveUserIp
  };
};

const handleSocketClose = async (ws: WebSocket) => {
  try {
    const userId = ws.userId;

    // ignore connections that never authenticated through joinServer
    if (!userId) {
      return;
    }

    untrackUserSocket(userId, ws);

    // voice belongs to the socket that joined it. a device that dies while another stays
    // connected would otherwise keep the user in the channel with no way back in or out
    if (ws.inVoice) {
      const voiceRuntime = VoiceRuntime.findRuntimeByUserId(userId);

      if (voiceRuntime) {
        voiceRuntime.removeUser(userId);

        await publishVoiceEvent(ServerEvents.USER_LEAVE_VOICE, {
          channelId: voiceRuntime.id,
          userId
        });

        // a moderator move shows a channel the user cannot see for as long as they are in it,
        // and the account's other devices would keep showing it
        await unpublishHiddenChannelFromUser(userId, voiceRuntime.id);
      }
    }

    // only mark as offline when there are no other active sessions
    if (userSockets.has(userId)) {
      return;
    }

    const user = await getUserById(userId);

    if (!user) return;

    usersIpMap.delete(user.id);
    userPresence.delete(user.id);
    pubsub.publish(ServerEvents.USER_LEAVE, user.id);

    eventBus.emit('user:left', {
      userId: user.id,
      username: user.name
    });

    logger.info('%s left the server', user.name);

    enqueueActivityLog({
      type: ActivityLogType.USER_LEFT,
      userId: user.id
    });
  } catch (error) {
    logger.error(
      `Error occurred while handling WebSocket close: ${getErrorMessage(error)}`
    );
  }
};

const createWsServer = async (server: http.Server) => {
  return new Promise<WebSocketServer>((resolve) => {
    // bun's ws from 1.4.4 takes ws's 100 MiB default, where it used to cap at 16 MiB. a socket
    // can send before it signs in, so the old cap is kept
    wss = new WebSocketServer({ server, maxPayload: 16 * 1024 * 1024 });

    wss.on('connection', (ws) => {
      try {
        ws.userId = undefined;

        ws.on('close', () => handleSocketClose(ws));

        ws.on('error', (err) => {
          logger.error('WebSocket client error:', err);
        });
      } catch (error) {
        logger.error(
          `Error occurred while handling WebSocket connection: ${getErrorMessage(error)}`
        );
      }
    });

    wss.on('close', () => {
      logger.debug('WebSocket server closed');
    });

    wss.on('error', (err) => {
      logger.error('WebSocket server error: %s', getErrorMessage(err));
    });

    applyWSSHandler({
      wss,
      router: appRouter,
      createContext,
      // a route's own refusals are expected, an internal error is a bug worth reporting
      onError: ({ error }) => {
        if (error.code === 'INTERNAL_SERVER_ERROR') {
          reportError(error.cause ?? error);
        }
      },
      keepAlive: {
        enabled: true,
        pingMs: 30_000,
        pongWaitMs: 5_000
      }
    });

    resolve(wss);
  });
};

export {
  clearUserSocketsForTests,
  closeAllSockets,
  createContext,
  createWsServer,
  disconnectSessions,
  disconnectUser,
  findVoiceSocket,
  getOnlineUserIds,
  getUserIp,
  getUserStatus,
  getUserWsCount,
  handleSocketClose,
  setUserPresence,
  trackUserSocket
};
