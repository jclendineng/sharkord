import { SettingsSection } from '@/components/server-screens/settings-shell/section';
import { getUrlFromServer } from '@/helpers/get-file-url';
import { getSessionStorageItem, SessionStorageKey } from '@/helpers/storage';
import { Button } from '@sharkord/ui';
import { memo, useCallback, useState } from 'react';
import { useTranslation } from 'react-i18next';
import { toast } from 'sonner';

// a download rather than a link, since the route needs the sign in token in a header
const DataExport = memo(() => {
  const { t } = useTranslation('settings');
  const [isExporting, setIsExporting] = useState(false);

  const onExport = useCallback(async () => {
    setIsExporting(true);

    try {
      const token = getSessionStorageItem(SessionStorageKey.TOKEN) ?? '';
      const response = await fetch(`${getUrlFromServer()}/export`, {
        headers: { Authorization: `Bearer ${token}` }
      });

      if (!response.ok) {
        throw new Error(`${response.status}`);
      }

      const blob = await response.blob();
      const url = URL.createObjectURL(blob);
      const link = document.createElement('a');

      link.href = url;
      link.download = 'sharkord-export.json';
      link.click();
      URL.revokeObjectURL(url);
    } catch {
      toast.error(t('failedDataExport'));
    } finally {
      setIsExporting(false);
    }
  }, [t]);

  return (
    <SettingsSection
      title={t('dataExportTitle')}
      description={t('dataExportDesc')}
    >
      <Button variant="outline" onClick={onExport} disabled={isExporting}>
        {t('dataExportBtn')}
      </Button>
    </SettingsSection>
  );
});

export { DataExport };
