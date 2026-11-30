import { requestConfirmation } from '@/features/dialogs/actions';
import { useCan } from '@/features/server/hooks';
import { getTRPCClient } from '@/lib/trpc';
import {
  ACTIVITY_LOG_CATEGORIES,
  getTrpcError,
  Permission,
  type TActivityLogCategory,
  type TActivityLogEntry
} from '@sharkord/shared';
import {
  Button,
  LoadingCard,
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue
} from '@sharkord/ui';
import { Trash2, X } from 'lucide-react';
import { memo, useCallback, useEffect, useRef, useState } from 'react';
import { useTranslation } from 'react-i18next';
import { toast } from 'sonner';
import { SettingsSection } from '../../settings-shell/section';
import { ActivityLogRow } from './row';

const ALL = 'all';
const CATEGORIES = Object.keys(
  ACTIVITY_LOG_CATEGORIES
) as TActivityLogCategory[];

type TMemberFilter = { id: number; name: string };

const ActivityLog = memo(() => {
  const { t } = useTranslation('settings');
  const can = useCan();
  const canClear = can(Permission.MANAGE_SETTINGS);
  const [entries, setEntries] = useState<TActivityLogEntry[]>([]);
  const [nextCursor, setNextCursor] = useState<number | null>(null);
  const [loading, setLoading] = useState(true);
  const [loadingMore, setLoadingMore] = useState(false);
  const [category, setCategory] = useState<string>(ALL);
  const [member, setMember] = useState<TMemberFilter | undefined>(undefined);
  // a page that lands after the filters changed again belongs to the old filters
  const requestRef = useRef(0);

  const fetchPage = useCallback(
    async (cursor?: number) => {
      const request = ++requestRef.current;

      try {
        const trpc = getTRPCClient();
        const page = await trpc.others.getActivityLog.query({
          cursor,
          category:
            category === ALL ? undefined : (category as TActivityLogCategory),
          userId: member?.id
        });

        if (request !== requestRef.current) return;

        setEntries((previous) =>
          cursor ? [...previous, ...page.entries] : page.entries
        );
        setNextCursor(page.nextCursor);
      } catch (error) {
        toast.error(getTrpcError(error, t('activityLogLoadFailed')));
      }
    },
    [category, member, t]
  );

  // only the first load replaces the card, a filter change keeps the list and its filters showing
  useEffect(() => {
    fetchPage().finally(() => setLoading(false));
  }, [fetchPage]);

  const onLoadMore = useCallback(async () => {
    if (!nextCursor) return;

    setLoadingMore(true);
    await fetchPage(nextCursor);
    setLoadingMore(false);
  }, [fetchPage, nextCursor]);

  const onMemberSelect = useCallback((id: number, name: string) => {
    setMember({ id, name });
  }, []);

  const onClearMember = useCallback(() => {
    setMember(undefined);
  }, []);

  const onClearLog = useCallback(async () => {
    const confirmed = await requestConfirmation({
      title: t('activityLogClearTitle'),
      message: t('activityLogClearMessage'),
      confirmLabel: t('activityLogClearConfirm'),
      variant: 'danger'
    });

    if (!confirmed) return;

    try {
      const trpc = getTRPCClient();

      await trpc.others.clearActivityLog.mutate();
      toast.success(t('activityLogCleared'));
      await fetchPage();
    } catch (error) {
      toast.error(getTrpcError(error, t('activityLogClearFailed')));
    }
  }, [fetchPage, t]);

  const filters = (
    <div className="flex flex-wrap items-center gap-2">
      <Select value={category} onValueChange={setCategory}>
        <SelectTrigger className="w-[200px]">
          <SelectValue />
        </SelectTrigger>
        <SelectContent>
          <SelectItem value={ALL}>{t('activityLogCategoryAll')}</SelectItem>
          {CATEGORIES.map((key) => (
            <SelectItem key={key} value={key}>
              {t(`activityLogCategories.${key}`)}
            </SelectItem>
          ))}
        </SelectContent>
      </Select>
      {member && (
        <Button variant="outline" size="sm" onClick={onClearMember}>
          {member.name}
          <X className="h-3 w-3" />
        </Button>
      )}
      {canClear && (
        <Button variant="outline" size="sm" onClick={onClearLog}>
          <Trash2 className="h-3 w-3" />
          {t('activityLogClear')}
        </Button>
      )}
    </div>
  );

  if (loading) {
    return <LoadingCard className="h-[600px]" />;
  }

  return (
    <SettingsSection
      title={t('activityLogTitle')}
      description={t('activityLogDesc')}
      action={filters}
    >
      {entries.length === 0 && (
        <p className="text-sm text-muted-foreground">{t('activityLogEmpty')}</p>
      )}

      <div className="divide-y">
        {entries.map((entry) => (
          <ActivityLogRow
            key={entry.id}
            entry={entry}
            onMemberSelect={onMemberSelect}
          />
        ))}
      </div>

      {nextCursor && (
        <Button
          variant="outline"
          className="w-full"
          disabled={loadingMore}
          onClick={onLoadMore}
        >
          {t('activityLogLoadMore')}
        </Button>
      )}
    </SettingsSection>
  );
});

export { ActivityLog };
