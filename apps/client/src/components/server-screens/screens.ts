import type { TGenericObject } from '@sharkord/shared';

export enum ServerScreen {
  SERVER_SETTINGS = 'SERVER_SETTINGS',
  CHANNEL_SETTINGS = 'CHANNEL_SETTINGS',
  CATEGORY_SETTINGS = 'CATEGORY_SETTINGS',
  USER_SETTINGS = 'USER_SETTINGS'
}

// the screen a sub page returns to when it is closed, instead of closing every screen
export type TServerScreenBack = {
  serverScreen: ServerScreen;
  props?: TGenericObject;
};

export type TServerScreenBaseProps = {
  close: () => void;
  isOpen: boolean;
};
