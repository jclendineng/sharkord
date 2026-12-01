import { PluginSlotRenderer } from '@/components/plugin-slot-renderer';
import { useCan, useUserSettingsPlugins } from '@/features/server/hooks';
import { Permission, PluginSlot } from '@sharkord/shared';
import {
  Bell,
  Headphones,
  Info,
  Keyboard,
  KeyRound,
  Package,
  SlidersHorizontal,
  User
} from 'lucide-react';
import { memo, useMemo } from 'react';
import { useTranslation } from 'react-i18next';
import type { TServerScreenBaseProps } from '../screens';
import { SettingsShell } from '../settings-shell';
import type { TSettingsEntry } from '../settings-shell/types';
import { About } from './about';
import { DataExport } from './data-export';
import { DeleteAccount } from './delete-account';
import { Devices } from './devices';
import { Hotkeys } from './hotkeys';
import { Notifications } from './notifications';
import { Others } from './others';
import { Password } from './password';
import { TwoFactor } from './password/two-factor';
import { Profile } from './profile';

type TUserSettingsProps = TServerScreenBaseProps & {
  tab?: string;
};

const UserSettings = memo(({ close, tab }: TUserSettingsProps) => {
  const { t } = useTranslation('settings');
  const can = useCan();
  const userSettingsPlugins = useUserSettingsPlugins();

  const entries = useMemo<TSettingsEntry[]>(
    () => [
      {
        id: 'profile',
        label: t('profileTab'),
        icon: User,
        content: <Profile />
      },
      {
        id: 'devices',
        label: t('devicesTab'),
        icon: Headphones,
        content: <Devices />
      },
      {
        id: 'hotkeys',
        label: t('hotkeysTab'),
        icon: Keyboard,
        content: <Hotkeys />
      },
      {
        id: 'password',
        label: t('accountTab'),
        icon: KeyRound,
        content: (
          <>
            <Password />
            <TwoFactor />
            <DataExport />
            <DeleteAccount />
          </>
        )
      },
      {
        id: 'notifications',
        label: t('notificationsTab'),
        icon: Bell,
        content: <Notifications />
      },
      {
        id: 'others',
        label: t('generalTab'),
        icon: SlidersHorizontal,
        content: <Others />
      },
      {
        id: 'about',
        label: t('aboutTab'),
        icon: Info,
        content: <About />
      }
    ],
    [t]
  );

  // the plugin owns everything inside its entry, so this renders its slot and
  // nothing else
  const pluginEntries = useMemo<TSettingsEntry[]>(() => {
    if (!can(Permission.USE_PLUGINS)) return [];

    return userSettingsPlugins.map((plugin) => ({
      id: `plugin-${plugin.pluginId}`,
      label: plugin.name,
      icon: Package,
      logo: plugin.logo,
      content: (
        <PluginSlotRenderer
          slotId={PluginSlot.USER_SETTINGS}
          onlyPluginId={plugin.pluginId}
        />
      )
    }));
  }, [can, userSettingsPlugins]);

  return (
    <SettingsShell
      title={t('userSettingsTitle')}
      close={close}
      entries={entries}
      pluginEntries={pluginEntries}
      initialId={tab}
    />
  );
});

export { UserSettings };
