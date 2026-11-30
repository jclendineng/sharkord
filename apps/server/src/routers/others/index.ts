import { t } from '../../utils/trpc';
import { changeLogoRoute } from './change-logo';
import { clearActivityLogRoute } from './clear-activity-log';
import { onServerSettingsUpdateRoute } from './events';
import { getActivityLogRoute } from './get-activity-log';
import { getSettingsRoute } from './get-settings';
import { getStorageSettingsRoute } from './get-storage-settings';
import { handshakeRoute } from './handshake';
import { joinServerRoute } from './join';
import { setOnboardingRoute } from './set-onboarding';
import { updateSettingsRoute } from './update-settings';
import { useSecretTokenRoute } from './use-secret-token';

export const othersRouter = t.router({
  joinServer: joinServerRoute,
  handshake: handshakeRoute,
  updateSettings: updateSettingsRoute,
  changeLogo: changeLogoRoute,
  getSettings: getSettingsRoute,
  onServerSettingsUpdate: onServerSettingsUpdateRoute,
  useSecretToken: useSecretTokenRoute,
  getStorageSettings: getStorageSettingsRoute,
  setOnboarding: setOnboardingRoute,
  getActivityLog: getActivityLogRoute,
  clearActivityLog: clearActivityLogRoute
});
