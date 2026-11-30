import { useDateLocale } from '@/hooks/use-date-locale';
import type { TBlockedUpload } from '@sharkord/shared';
import { format, formatDistanceToNow } from 'date-fns';
import { memo } from 'react';
import { useTranslation } from 'react-i18next';

type TBlockedUploadsProps = {
  blockedUploads: TBlockedUpload[];
};

const BlockedUploads = memo(({ blockedUploads }: TBlockedUploadsProps) => {
  const { t } = useTranslation('settings');
  const dateLocale = useDateLocale();

  if (blockedUploads.length === 0) return null;

  return (
    <div className="rounded-lg border p-4">
      <div className="mb-1 text-sm font-medium">{t('blockedUploadsTitle')}</div>
      <div className="mb-3 text-xs text-muted-foreground">
        {t('blockedUploadsDesc')}
      </div>
      <div className="space-y-2">
        {blockedUploads.map((upload) => (
          <div
            key={upload.id}
            className="flex items-center justify-between gap-4"
          >
            <div className="min-w-0">
              <div className="truncate text-sm">
                {upload.userName ?? t('common:unknownUser')}
                {' · '}
                <span className="font-mono">{upload.fileName}</span>
              </div>
              <div className="truncate text-xs text-destructive">
                {upload.signature}
              </div>
            </div>
            <span
              className="shrink-0 text-xs text-muted-foreground"
              title={format(upload.createdAt, 'PPP p', { locale: dateLocale })}
            >
              {formatDistanceToNow(upload.createdAt, {
                addSuffix: true,
                locale: dateLocale
              })}
            </span>
          </div>
        ))}
      </div>
    </div>
  );
});

BlockedUploads.displayName = 'BlockedUploads';

export { BlockedUploads };
