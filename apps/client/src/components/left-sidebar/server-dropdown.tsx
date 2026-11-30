import { openDialog, requestConfirmation } from '@/features/dialogs/actions';
import { openServerScreen } from '@/features/server-screens/actions';
import { disconnectFromServer } from '@/features/server/actions';
import {
  Permission,
  TestId,
  USER_MODERATION_PERMISSIONS
} from '@sharkord/shared';
import {
  Button,
  DropdownMenu,
  DropdownMenuContent,
  DropdownMenuItem,
  DropdownMenuLabel,
  DropdownMenuSeparator,
  DropdownMenuTrigger
} from '@sharkord/ui';
import { Menu } from 'lucide-react';
import { memo, useCallback, useMemo } from 'react';
import { useTranslation } from 'react-i18next';
import { Dialog } from '../dialogs/dialogs';
import { Protect } from '../protect';
import { ServerScreen } from '../server-screens/screens';

const openCreateCategory = () => {
  openDialog(Dialog.CREATE_CATEGORY);
};

const openServerSettings = () => {
  openServerScreen(ServerScreen.SERVER_SETTINGS);
};

const ServerDropdownMenu = memo(() => {
  const { t } = useTranslation('sidebar');
  const serverSettingsPermissions = useMemo(
    () => [
      Permission.MANAGE_SETTINGS,
      Permission.MANAGE_ROLES,
      Permission.MANAGE_EMOJIS,
      Permission.MANAGE_SOUNDBOARD,
      Permission.MANAGE_STORAGE,
      ...USER_MODERATION_PERMISSIONS,
      Permission.MANAGE_INVITES,
      Permission.VIEW_ACTIVITY_LOG
    ],
    []
  );

  const handleDisconnectClick = useCallback(async () => {
    const confirmed = await requestConfirmation({
      title: t('disconnectConfirmTitle'),
      message: t('disconnectConfirmMsg'),
      confirmLabel: t('disconnect')
    });

    if (confirmed) {
      disconnectFromServer();
    }
  }, [t]);

  return (
    <DropdownMenu>
      <DropdownMenuTrigger asChild>
        <Button
          data-testid={TestId.SERVER_MENU_TRIGGER}
          variant="ghost"
          size="icon"
          aria-label={t('server')}
        >
          <Menu className="h-4 w-4 text-muted-foreground" />
        </Button>
      </DropdownMenuTrigger>
      <DropdownMenuContent>
        <DropdownMenuLabel>{t('server')}</DropdownMenuLabel>
        <DropdownMenuSeparator />
        <Protect permission={Permission.MANAGE_CATEGORIES}>
          <DropdownMenuItem
            data-testid={TestId.SERVER_MENU_ADD_CATEGORY}
            onClick={openCreateCategory}
          >
            {t('addCategory')}
          </DropdownMenuItem>
        </Protect>
        <Protect permission={serverSettingsPermissions}>
          <DropdownMenuItem
            data-testid={TestId.SERVER_MENU_SERVER_SETTINGS}
            onClick={openServerSettings}
          >
            {t('serverSettings')}
          </DropdownMenuItem>
          <DropdownMenuSeparator />
        </Protect>
        <DropdownMenuItem
          data-testid={TestId.SERVER_MENU_DISCONNECT}
          onClick={handleDisconnectClick}
          className="text-destructive focus:text-destructive"
        >
          {t('disconnect')}
        </DropdownMenuItem>
      </DropdownMenuContent>
    </DropdownMenu>
  );
});

export { ServerDropdownMenu };
