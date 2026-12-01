import { useDateLocale } from '@/hooks/use-date-locale';
import type { TActivityLogEntry } from '@sharkord/shared';
import { format, formatDistanceToNow } from 'date-fns';
import { memo, useCallback, useMemo } from 'react';
import { useTranslation } from 'react-i18next';
import { getEntryKey } from './helpers';

type TActivityLogRowProps = {
  entry: TActivityLogEntry;
  onMemberSelect: (id: number, name: string) => void;
};

const ActivityLogRow = memo(
  ({ entry, onMemberSelect }: TActivityLogRowProps) => {
    const { t } = useTranslation('settings');
    const dateLocale = useDateLocale();
    const deleted = t('activityLogDeleted');
    const userName = entry.userName ?? t('common:unknownUser');

    const sentence = useMemo(() => {
      const values: Record<string, string> = {
        user: userName,
        type: entry.type
      };

      for (const [key, value] of Object.entries(entry.params)) {
        values[key] = value === null ? deleted : String(value);
      }

      return t(`activityLogEntries.${getEntryKey(entry)}`, {
        ...values,
        interpolation: { escapeValue: false }
      });
    }, [entry, userName, deleted, t]);

    const { reason, fields, signature } = entry.params;

    const onUserClick = useCallback(() => {
      if (entry.userId) onMemberSelect(entry.userId, userName);
    }, [entry.userId, userName, onMemberSelect]);

    return (
      <div className="flex items-start justify-between gap-4 py-2">
        <div className="min-w-0 space-y-0.5">
          <div className="text-sm">{sentence}</div>
          {reason && (
            <div className="text-xs text-muted-foreground">
              {t('activityLogReason', { reason })}
            </div>
          )}
          {fields && (
            <div className="text-xs text-muted-foreground">
              {t('activityLogFields', { fields })}
            </div>
          )}
          {signature && (
            <div className="text-xs text-destructive">{signature}</div>
          )}
          <div className="flex items-center gap-2 text-xs text-muted-foreground">
            {entry.userId && (
              <button
                type="button"
                className="text-left hover:underline"
                onClick={onUserClick}
              >
                {t('activityLogOnlyMember', { user: userName })}
              </button>
            )}
            {entry.ip && <span className="font-mono">{entry.ip}</span>}
          </div>
        </div>
        <span
          className="shrink-0 text-xs text-muted-foreground"
          title={format(entry.createdAt, 'PPP p', { locale: dateLocale })}
        >
          {formatDistanceToNow(entry.createdAt, {
            addSuffix: true,
            locale: dateLocale
          })}
        </span>
      </div>
    );
  }
);

ActivityLogRow.displayName = 'ActivityLogRow';

export { ActivityLogRow };
