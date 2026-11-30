import { z } from 'zod';
import {
  ChannelPermission,
  type ServerFeature,
  type TFile,
  type TSettings,
  type TUser
} from '.';
import type { WithOptional } from './type-utils';

export enum ChannelType {
  TEXT = 'TEXT',
  VOICE = 'VOICE'
}

export enum StreamKind {
  AUDIO = 'audio',
  VIDEO = 'video',
  SCREEN = 'screen',
  SCREEN_AUDIO = 'screen_audio',
  EXTERNAL_VIDEO = 'external_video',
  EXTERNAL_AUDIO = 'external_audio'
}

export const PRODUCIBLE_STREAM_KINDS = [
  StreamKind.AUDIO,
  StreamKind.VIDEO,
  StreamKind.SCREEN,
  StreamKind.SCREEN_AUDIO
] as const;

export type TProducibleStreamKind = (typeof PRODUCIBLE_STREAM_KINDS)[number];

export type TExternalStreamTrackKind = 'audio' | 'video';

export type TExternalStreamTracks = {
  audio?: boolean;
  video?: boolean;
};

export type TStreamQualityLayer = {
  spatialLayer: number;
  label: string;
};

export type TStreamQuality =
  { mode: 'auto' } | { mode: 'layer'; spatialLayer: number };

export type TRemoteProducerIds = {
  remoteVideoIds: number[];
  remoteAudioIds: number[];
  remoteScreenIds: number[];
  remoteScreenAudioIds: number[];
  remoteExternalStreamIds: number[];
};

export type TPublicServerSettings = Pick<
  TSettings,
  | 'name'
  | 'description'
  | 'serverId'
  | 'storageUploadEnabled'
  | 'directMessagesEnabled'
  | 'storageQuota'
  | 'storageUploadMaxFileSize'
  | 'storageFileSharingInDirectMessages'
  | 'storageMaxAvatarSize'
  | 'storageMaxBannerSize'
  | 'storageMaxFilesPerMessage'
  | 'storageSpaceQuotaByUser'
  | 'storageOverflowAction'
  | 'enablePlugins'
  | 'webRtcSimulcastEnabled'
  | 'enableSearch'
  | 'showWelcomeDialog'
  | 'onboardingMessageId'
> & {
  webRtcMaxBitrate: number;
  // a gif provider key is set, so the pickers offer gifs
  gifsEnabled: boolean;
  soundSearchEnabled: boolean;
};

// one gif from the provider, sized for the picker and for the message it is sent in
export type TGif = {
  id: string;
  title: string;
  url: string;
  previewUrl: string;
  width: number;
  height: number;
};

export type TGifPage = {
  gifs: TGif[];
  hasMore: boolean;
};

// a sound from a freesound search, only ever one free to reuse: cc0, or cc by with credit
export type TFreesoundSound = {
  id: number;
  name: string;
  username: string;
  license: 'CC0' | 'CC BY';
  duration: number;
  previewUrl: string;
};

export type TFreesoundPage = {
  sounds: TFreesoundSound[];
  hasMore: boolean;
};

// a tile the gif picker opens with, the search it runs and a gif to show behind it
export type TGifCategory = {
  term: string;
  previewUrl: string;
};

export type TMessageMediaMetadata = {
  kind: 'media';
  url: string;
  title?: string;
  description?: string;
  mediaType: 'image' | 'video' | 'audio';
};

export type TMessageOpenGraphMetadata = {
  kind: 'open_graph';
  url: string;
  title?: string;
  siteName?: string;
  description?: string;
  mediaType: string;
  images?: string[];
  videos?: string[];
  favicons?: string[];
};

export type TMessageMetadata =
  TMessageMediaMetadata | TMessageOpenGraphMetadata;

export enum UserStatus {
  ONLINE = 'online',
  IDLE = 'idle',
  DND = 'dnd',
  OFFLINE = 'offline'
}

export type TOwnUser = WithOptional<TUser, 'identity'>;

export type TConnectionParams = {
  token: string;
};

export type TTempFile = {
  id: string;
  originalName: string;
  size: number;
  md5: string;
  path: string;
  extension: string;
  userId: number | null;
};

// what POST /upload answers with, the temporary file without where it sits on disk
export type TUploadedFile = Omit<TTempFile, 'path'>;

export type TServerInfo = Pick<
  TSettings,
  'serverId' | 'name' | 'description' | 'allowNewUsers' | 'reportEmail'
> & {
  logo: TFile | null;
  version?: string;
  oidcEnabled: boolean;
  oidcDisableLocalLogin: boolean;
  // the key the server signs relay pushes with, which the app asks the relay to seal into the
  // device's ticket. null while push is turned off
  pushRelayKey: string | null;
  // what this fork adds over upstream, which leaves it out
  features: ServerFeature[];
  // the web client's error reporting project, sent through the server's /error-report. missing
  // when reporting is off
  errorReportingDsn?: string;
};

export enum OidcError {
  ACCESS_DENIED = 'access_denied',
  INVALID_STATE = 'invalid_state',
  EXPIRED = 'expired',
  RATE_LIMITED = 'rate_limited',
  REGISTRATION_CLOSED = 'registration_closed',
  SERVER_ERROR = 'server_error'
}

export type TWebAppManifest = {
  name: string;
  short_name: string;
  description: string;
  start_url: string;
  display: string;
  background_color: string;
  theme_color: string;
  icons: Array<{
    src: string;
    sizes: string;
    type: string;
    purpose?: string;
  }>;
};

export type TArtifact = {
  name: string;
  target: string;
  size: number;
  checksum: string;
};

export type TVersionInfo = {
  version: string;
  releaseDate: string;
  artifacts: TArtifact[];
};

export type TIpInfo = {
  ip: string;
  hostname: string;
  city: string;
  region: string;
  country: string;
  loc: string;
  org: string;
  postal: string;
  timezone: string;
};

export type TChannelPermissionsMap = Record<ChannelPermission, boolean>;

export type TChannelUserPermissionsMap = Record<
  number,
  { channelId: number; permissions: TChannelPermissionsMap }
>;

export type TReadStateMap = Record<number, number>;

// friends.get, as user ids
export type TFriendLists = {
  friends: number[];
  // asked by them, waiting on this user
  incoming: number[];
  // asked by this user, waiting on them
  outgoing: number[];
  // blocked by this user
  blocked: number[];
};

export type TDirectMessageConversation = {
  channelId: number;
  userId: number;
  unreadCount: number;
  lastMessageAt: number;
  // the newest message as plain text for the list, empty for one that is only attachments,
  // null before anything was said
  lastMessagePreview: string | null;
  lastMessageUserId: number | null;
  // a group conversation, its name and everyone in it but you. userId is then one of them
  group: { name: string | null; memberIds: number[] } | null;
  // when this user closed it, it stays closed until a message newer than this
  closedAt: number | null;
};

// createdAt alone is not unique, two messages sent in the same millisecond
// would straddle a page boundary and the second would never be returned
export type TMessagesCursor = {
  createdAt: number;
  id: number;
};

export const zMessagesCursor = z.object({
  createdAt: z.number(),
  id: z.number()
});

export const DEFAULT_PROFILE_COLOR = '#262626';

export const HEX_COLOR_REGEX = /^#([A-Fa-f0-9]{6}|[A-Fa-f0-9]{3})$/;

export const INVITE_CODE_REGEX = /^[A-Za-z0-9_-]+$/;

// true only when the whole string is made of emoji characters (pictographs plus the
// joiners, variation selectors, skin tones and flag parts that compose them), so a unicode
// emoji is told apart from a custom emoji name without an exhaustive table and no other
// text can ride along with it
export const EMOJI_CHARACTER_REGEX =
  /^(?:\p{Extended_Pictographic}|\p{Emoji_Component})+$/u;

// standard emoji reactions are stored as the github shortcode the picker hands over ('fox'),
// not as the character, so the character test alone rejects every one of them
export const EMOJI_SHORTCODE_REGEX = /^[a-z0-9_+-]+$/;
