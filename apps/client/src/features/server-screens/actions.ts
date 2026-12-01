import type { ServerScreen } from '@/components/server-screens/screens';
import {
  getSessionStorageItem,
  removeSessionStorageItem,
  SessionStorageKey,
  setSessionStorageItem
} from '@/helpers/storage';
import type { TGenericObject } from '@sharkord/shared';
import { setMobileDrawer } from '../app/actions';
import { connectedSelector } from '../server/selectors';
import { store } from '../store';
import { serverScreenSliceActions } from './slice';

export const openServerScreen = (
  serverScreen: ServerScreen,
  props?: TGenericObject
) => {
  // a settings screen opened from the channel list would otherwise sit under it on a phone
  setMobileDrawer(undefined);
  store.dispatch(
    serverScreenSliceActions.openServerScreen({ serverScreen, props })
  );
  rememberServerScreen({ serverScreen, props });
};

export const closeServerScreens = () => {
  store.dispatch(serverScreenSliceActions.closeServerScreens());
  forgetServerScreen();
};

type TRememberedServerScreen = {
  serverScreen: ServerScreen;
  props?: TGenericObject;
};

// the open screen and the page on it are kept in the tab's session storage, so a refresh opens
// them again. a new tab or signing out starts from the channel
const rememberServerScreen = (screen: TRememberedServerScreen) => {
  setSessionStorageItem(
    SessionStorageKey.OPEN_SERVER_SCREEN,
    JSON.stringify(screen)
  );
};

const readRememberedServerScreen = (): TRememberedServerScreen | undefined => {
  const serialized = getSessionStorageItem(
    SessionStorageKey.OPEN_SERVER_SCREEN
  );

  if (!serialized) return undefined;

  try {
    return JSON.parse(serialized) as TRememberedServerScreen;
  } catch {
    return undefined;
  }
};

export const forgetServerScreen = () => {
  removeSessionStorageItem(SessionStorageKey.OPEN_SERVER_SCREEN);
};

// the page picked on the open screen, opened with it after a refresh
export const rememberServerScreenTab = (tab: string) => {
  const remembered = readRememberedServerScreen();

  if (!remembered) return;

  rememberServerScreen({
    ...remembered,
    props: { ...remembered.props, tab }
  });
};

// only once joined: a server that stopped to ask for its password has nothing to show behind it
export const restoreServerScreen = () => {
  const remembered = readRememberedServerScreen();
  const connected = connectedSelector(store.getState());

  if (!remembered || !connected) return;

  openServerScreen(remembered.serverScreen, remembered.props);
};

export const resetServerScreens = () => {
  store.dispatch(serverScreenSliceActions.resetServerScreens());
};
