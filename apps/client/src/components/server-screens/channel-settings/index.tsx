import { useCan } from '@/features/server/hooks';
import { Permission } from '@sharkord/shared';
import { Settings, Shield, Webhook } from 'lucide-react';
import { memo, useMemo } from 'react';
import { useTranslation } from 'react-i18next';
import type { TServerScreenBaseProps } from '../screens';
import { SettingsShell } from '../settings-shell';
import type { TSettingsEntry } from '../settings-shell/types';
import { General } from './general';
import { ChannelPermissions } from './permissions';
import { Webhooks } from './webhooks';

type TChannelSettingsProps = TServerScreenBaseProps & {
  channelId: number;
  tab?: string;
};

const ChannelSettings = memo(
  ({ close, channelId, tab }: TChannelSettingsProps) => {
    const { t } = useTranslation('settings');

    const can = useCan();

    const entries = useMemo<TSettingsEntry[]>(() => {
      const all = [
        {
          id: 'general',
          label: t('generalTab'),
          icon: Settings,
          content: <General channelId={channelId} />,
          permission: Permission.MANAGE_CHANNELS
        },
        {
          id: 'permissions',
          label: t('permissionsTab'),
          icon: Shield,
          content: <ChannelPermissions channelId={channelId} />,
          permission: Permission.MANAGE_CHANNEL_PERMISSIONS
        },
        {
          id: 'webhooks',
          label: t('webhooksTab'),
          icon: Webhook,
          content: <Webhooks channelId={channelId} />,
          permission: Permission.MANAGE_CHANNELS
        }
      ];

      return all
        .filter((entry) => can(entry.permission))
        .map(({ id, label, icon, content }) => ({ id, label, icon, content }));
    }, [t, can, channelId]);

    return (
      <SettingsShell
        title={t('channelSettingsTitle')}
        close={close}
        entries={entries}
        initialId={tab}
      />
    );
  }
);

export { ChannelSettings };
