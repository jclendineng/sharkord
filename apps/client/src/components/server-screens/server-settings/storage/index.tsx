import { SettingsSection } from '@/components/server-screens/settings-shell/section';
import { useSettingsForm } from '@/components/server-screens/settings-shell/use-settings-form';
import { useAdminStorage } from '@/features/server/admin/hooks';
import { getTRPCClient } from '@/lib/trpc';
import {
  STORAGE_DEFAULT_IMAGE_OPTIMIZATION_QUALITY,
  STORAGE_DEFAULT_MAX_AVATAR_SIZE,
  STORAGE_DEFAULT_MAX_BANNER_SIZE,
  STORAGE_DEFAULT_MAX_FILES_PER_MESSAGE,
  STORAGE_DEFAULT_SIGNED_URLS_TTL_SECONDS,
  STORAGE_MAX_AVATAR_SIZE,
  STORAGE_MAX_BANNER_SIZE,
  STORAGE_MAX_FILES_PER_MESSAGE,
  STORAGE_MAX_FILE_SIZE,
  STORAGE_MAX_IMAGE_OPTIMIZATION_QUALITY,
  STORAGE_MAX_QUOTA,
  STORAGE_MAX_QUOTA_PER_USER,
  STORAGE_MAX_SIGNED_URLS_TTL_SECONDS,
  STORAGE_MIN_FILES_PER_MESSAGE,
  STORAGE_MIN_FILE_SIZE,
  STORAGE_MIN_IMAGE_OPTIMIZATION_QUALITY,
  STORAGE_MIN_QUOTA,
  STORAGE_MIN_QUOTA_PER_USER,
  STORAGE_MIN_SIGNED_URLS_TTL_SECONDS,
  STORAGE_OVERFLOW_ACTION,
  STORAGE_QUOTA,
  StorageOverflowAction,
  type TStorageSettings
} from '@sharkord/shared';
import {
  Button,
  Group,
  LoadingCard,
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
  Separator,
  Slider,
  Switch
} from '@sharkord/ui';
import { filesize } from 'filesize';
import { memo, useCallback, useEffect, useMemo } from 'react';
import { useTranslation } from 'react-i18next';
import { BlockedUploads } from './blocked-uploads';
import { DiskMetrics } from './metrics';
import { NumberInput } from './number-input';
import { PluginStorageUsage } from './plugin-usage';
import {
  MAX_AVATAR_SIZE_PRESETS,
  MAX_BANNER_SIZE_PRESETS,
  MAX_FILES_PER_MESSAGE_PRESETS,
  MAX_FILE_SIZE_PRESETS,
  QUOTA_BY_USER_PRESETS,
  QUOTA_PRESETS,
  SIGNED_URLS_TTL_PRESETS
} from './presets';
import { StorageSizeControl } from './storage-size-control';

const clamp = (value: number, min: number, max: number) =>
  Math.max(min, Math.min(value, max));

const INITIAL_VALUES: TStorageSettings = {
  storageOverflowAction: STORAGE_OVERFLOW_ACTION,
  storageSpaceQuotaByUser: STORAGE_MAX_QUOTA_PER_USER,
  storageFileSharingInDirectMessages: true,
  storageUploadEnabled: true,
  storageUploadMaxFileSize: STORAGE_MAX_FILE_SIZE,
  storageMaxAvatarSize: STORAGE_DEFAULT_MAX_AVATAR_SIZE,
  storageMaxBannerSize: STORAGE_DEFAULT_MAX_BANNER_SIZE,
  storageMaxFilesPerMessage: STORAGE_DEFAULT_MAX_FILES_PER_MESSAGE,
  storageQuota: STORAGE_QUOTA,
  storageSignedUrlsTtlSeconds: STORAGE_DEFAULT_SIGNED_URLS_TTL_SECONDS,
  storageImageOptimizationEnabled: false,
  storageImageOptimizationQuality: STORAGE_DEFAULT_IMAGE_OPTIMIZATION_QUALITY
};

const toSizeLabel = (value: unknown) =>
  filesize(Number(value ?? 0), { output: 'object', standard: 'jedec' });

const Storage = memo(() => {
  const { t } = useTranslation('settings');
  const {
    storageSettings,
    diskMetrics,
    pluginStorage,
    blockedUploads,
    loading
  } = useAdminStorage();

  const onSave = useCallback(async (values: TStorageSettings) => {
    const trpc = getTRPCClient();

    await trpc.others.updateSettings.mutate({
      storageUploadEnabled: values.storageUploadEnabled,
      storageFileSharingInDirectMessages:
        values.storageFileSharingInDirectMessages,
      storageQuota: values.storageQuota,
      storageUploadMaxFileSize: values.storageUploadMaxFileSize,
      storageMaxAvatarSize: values.storageMaxAvatarSize,
      storageMaxBannerSize: values.storageMaxBannerSize,
      storageMaxFilesPerMessage: values.storageMaxFilesPerMessage,
      storageSpaceQuotaByUser: values.storageSpaceQuotaByUser,
      storageOverflowAction:
        values.storageOverflowAction as StorageOverflowAction,
      storageSignedUrlsTtlSeconds: values.storageSignedUrlsTtlSeconds,
      storageImageOptimizationEnabled: values.storageImageOptimizationEnabled,
      storageImageOptimizationQuality: values.storageImageOptimizationQuality
    });
  }, []);

  const { values, onChange, reset } = useSettingsForm<TStorageSettings>({
    initialValues: INITIAL_VALUES,
    onSave,
    successMessage: t('storageSettingsUpdated'),
    errorMessage: t('failedUpdateStorageSettings')
  });

  useEffect(() => {
    if (storageSettings) reset(storageSettings);
  }, [storageSettings, reset]);

  const labels = useMemo(
    () => ({
      storageUploadMaxFileSize: toSizeLabel(values.storageUploadMaxFileSize),
      storageSpaceQuotaByUser: toSizeLabel(values.storageSpaceQuotaByUser),
      storageQuota: toSizeLabel(values.storageQuota),
      storageMaxAvatarSize: toSizeLabel(values.storageMaxAvatarSize),
      storageMaxBannerSize: toSizeLabel(values.storageMaxBannerSize)
    }),
    [values]
  );

  const onMaxFilesPerMessageChange = useCallback(
    (nextValue: number) => {
      onChange('storageMaxFilesPerMessage', Math.round(nextValue));
    },
    [onChange]
  );

  const onImageOptimizationQualityChange = useCallback(
    (nextValue: number) => {
      onChange('storageImageOptimizationQuality', Math.round(nextValue));
    },
    [onChange]
  );

  const onSignedUrlsTtlChange = useCallback(
    (nextMinutes: number) => {
      onChange(
        'storageSignedUrlsTtlSeconds',
        clamp(
          Math.round(nextMinutes) * 60,
          STORAGE_MIN_SIGNED_URLS_TTL_SECONDS,
          STORAGE_MAX_SIGNED_URLS_TTL_SECONDS
        )
      );
    },
    [onChange]
  );

  const onStorageUploadEnabledChange = useCallback(
    (checked: boolean) => onChange('storageUploadEnabled', checked),
    [onChange]
  );
  const onStorageFileSharingInDirectMessagesChange = useCallback(
    (checked: boolean) =>
      onChange('storageFileSharingInDirectMessages', checked),
    [onChange]
  );
  const onStorageQuotaChange = useCallback(
    (value: number) => onChange('storageQuota', value),
    [onChange]
  );
  const onStorageUploadMaxFileSizeChange = useCallback(
    (value: number) => onChange('storageUploadMaxFileSize', value),
    [onChange]
  );
  const onStorageMaxAvatarSizeChange = useCallback(
    (value: number) => onChange('storageMaxAvatarSize', value),
    [onChange]
  );
  const onStorageMaxBannerSizeChange = useCallback(
    (value: number) => onChange('storageMaxBannerSize', value),
    [onChange]
  );
  const onStorageSpaceQuotaByUserChange = useCallback(
    (value: number) => onChange('storageSpaceQuotaByUser', value),
    [onChange]
  );
  const onStorageOverflowActionChange = useCallback(
    (value: string) =>
      onChange('storageOverflowAction', value as StorageOverflowAction),
    [onChange]
  );
  const onStorageImageOptimizationEnabledChange = useCallback(
    (checked: boolean) => onChange('storageImageOptimizationEnabled', checked),
    [onChange]
  );

  // the preset buttons are drawn in a loop, so each carries its value and they share a handler
  const onMaxFilesPerMessagePresetClick = useCallback(
    (e: React.MouseEvent<HTMLButtonElement>) => {
      onChange(
        'storageMaxFilesPerMessage',
        Number(e.currentTarget.dataset.value)
      );
    },
    [onChange]
  );

  const onSignedUrlsTtlPresetClick = useCallback(
    (e: React.MouseEvent<HTMLButtonElement>) => {
      onChange(
        'storageSignedUrlsTtlSeconds',
        Number(e.currentTarget.dataset.value)
      );
    },
    [onChange]
  );

  const onImageOptimizationQualitySliderChange = useCallback(
    (sliderValues: number[]) => {
      onChange(
        'storageImageOptimizationQuality',
        clamp(
          Math.round(sliderValues[0]),
          STORAGE_MIN_IMAGE_OPTIMIZATION_QUALITY,
          STORAGE_MAX_IMAGE_OPTIMIZATION_QUALITY
        )
      );
    },
    [onChange]
  );

  if (loading) {
    return <LoadingCard className="h-[600px]" />;
  }

  return (
    <SettingsSection title={t('storageTitle')}>
      <DiskMetrics diskMetrics={diskMetrics!} />

      <PluginStorageUsage pluginStorage={pluginStorage} />

      <BlockedUploads blockedUploads={blockedUploads} />

      <Group
        label={t('allowUploadsLabel')}
        description={t('allowUploadsDesc')}
        inline
      >
        <Switch
          checked={!!values.storageUploadEnabled}
          onCheckedChange={onStorageUploadEnabledChange}
        />
      </Group>

      <Group
        label={t('allowFileSharingInDMsLabel')}
        description={t('allowFileSharingInDMsDesc')}
        inline
      >
        <Switch
          checked={!!values.storageFileSharingInDirectMessages}
          onCheckedChange={onStorageFileSharingInDirectMessagesChange}
          disabled={!values.storageUploadEnabled}
        />
      </Group>

      <Group
        label={t('quotaLabel')}
        description={t('quotaDesc')}
        help={t('quotaHelp')}
      >
        <StorageSizeControl
          value={Number(values.storageQuota)}
          max={STORAGE_MAX_QUOTA}
          min={STORAGE_MIN_QUOTA}
          disabled={!values.storageUploadEnabled}
          onChange={onStorageQuotaChange}
          preview={
            <>
              {labels.storageQuota.value} {labels.storageQuota.unit}
            </>
          }
          presets={QUOTA_PRESETS}
        />
      </Group>

      <Group label={t('maxFileSizeLabel')} description={t('maxFileSizeDesc')}>
        <StorageSizeControl
          value={Number(values.storageUploadMaxFileSize)}
          max={STORAGE_MAX_FILE_SIZE}
          min={STORAGE_MIN_FILE_SIZE}
          disabled={!values.storageUploadEnabled}
          onChange={onStorageUploadMaxFileSizeChange}
          preview={
            <>
              {labels.storageUploadMaxFileSize.value}{' '}
              {labels.storageUploadMaxFileSize.unit}
            </>
          }
          presets={MAX_FILE_SIZE_PRESETS}
        />
      </Group>

      <Group
        label={t('maxAvatarSizeLabel')}
        description={t('maxAvatarSizeDesc')}
      >
        <StorageSizeControl
          value={Number(values.storageMaxAvatarSize)}
          max={STORAGE_MAX_AVATAR_SIZE}
          min={STORAGE_MIN_FILE_SIZE}
          disabled={!values.storageUploadEnabled}
          onChange={onStorageMaxAvatarSizeChange}
          preview={
            <>
              {labels.storageMaxAvatarSize.value}{' '}
              {labels.storageMaxAvatarSize.unit}
            </>
          }
          presets={MAX_AVATAR_SIZE_PRESETS}
        />
      </Group>

      <Group
        label={t('maxBannerSizeLabel')}
        description={t('maxBannerSizeDesc')}
      >
        <StorageSizeControl
          value={Number(values.storageMaxBannerSize)}
          max={STORAGE_MAX_BANNER_SIZE}
          min={STORAGE_MIN_FILE_SIZE}
          disabled={!values.storageUploadEnabled}
          onChange={onStorageMaxBannerSizeChange}
          preview={
            <>
              {labels.storageMaxBannerSize.value}{' '}
              {labels.storageMaxBannerSize.unit}
            </>
          }
          presets={MAX_BANNER_SIZE_PRESETS}
        />
      </Group>

      <Group label={t('quotaPerUserLabel')} description={t('quotaPerUserDesc')}>
        <StorageSizeControl
          value={Number(values.storageSpaceQuotaByUser)}
          max={STORAGE_MAX_QUOTA_PER_USER}
          min={STORAGE_MIN_QUOTA_PER_USER}
          disabled={!values.storageUploadEnabled}
          onChange={onStorageSpaceQuotaByUserChange}
          preview={
            Number(values.storageSpaceQuotaByUser) === 0 ? (
              t('unlimitedLabel')
            ) : (
              <>
                {labels.storageSpaceQuotaByUser.value}{' '}
                {labels.storageSpaceQuotaByUser.unit}
              </>
            )
          }
          presets={QUOTA_BY_USER_PRESETS}
        />
      </Group>

      <Group
        label={t('maxFilesPerMessageLabel')}
        description={t('maxFilesPerMessageDesc')}
      >
        <div className="flex items-center max-w-150 justify-between">
          <div className="flex items-center gap-2">
            <NumberInput
              className="border-input bg-background text-foreground h-8 w-28 rounded-md border px-2 text-sm"
              min={STORAGE_MIN_FILES_PER_MESSAGE}
              max={STORAGE_MAX_FILES_PER_MESSAGE}
              step={1}
              value={Number(values.storageMaxFilesPerMessage)}
              disabled={!values.storageUploadEnabled}
              onChange={onMaxFilesPerMessageChange}
            />
            <span className="text-xs text-muted-foreground">
              {t('filesUnit')}
            </span>
          </div>

          <div className="flex items-center gap-2">
            {MAX_FILES_PER_MESSAGE_PRESETS.map((preset) => (
              <Button
                key={preset.value}
                size="sm"
                variant="outline"
                disabled={!values.storageUploadEnabled}
                data-value={preset.value}
                onClick={onMaxFilesPerMessagePresetClick}
              >
                {preset.label}
              </Button>
            ))}
          </div>
        </div>
      </Group>

      <Group
        label={t('overflowActionLabel')}
        description={t('overflowActionDesc')}
      >
        <Select
          onValueChange={onStorageOverflowActionChange}
          value={values.storageOverflowAction}
          disabled={!values.storageUploadEnabled}
        >
          <SelectTrigger className="w-[230px]">
            <SelectValue placeholder={t('overflowActionPlaceholder')} />
          </SelectTrigger>
          <SelectContent>
            <SelectItem value={StorageOverflowAction.DELETE_OLD_FILES}>
              {t('overflowDeleteOldFiles')}
            </SelectItem>
            <SelectItem value={StorageOverflowAction.PREVENT_UPLOADS}>
              {t('overflowPreventUploads')}
            </SelectItem>
          </SelectContent>
        </Select>
      </Group>

      <Separator />

      <Group
        label={t('imageOptimizationLabel')}
        description={t('imageOptimizationDesc')}
        inline
      >
        <Switch
          checked={!!values.storageImageOptimizationEnabled}
          onCheckedChange={onStorageImageOptimizationEnabledChange}
          disabled={!values.storageUploadEnabled}
        />
      </Group>

      <Group label={t('imageQualityLabel')} description={t('imageQualityDesc')}>
        <div className="max-w-150 space-y-2">
          <Slider
            value={[Number(values.storageImageOptimizationQuality)]}
            max={STORAGE_MAX_IMAGE_OPTIMIZATION_QUALITY}
            min={STORAGE_MIN_IMAGE_OPTIMIZATION_QUALITY}
            step={1}
            disabled={
              !values.storageUploadEnabled ||
              !values.storageImageOptimizationEnabled
            }
            onValueChange={onImageOptimizationQualitySliderChange}
            rightSlot={
              <span className="text-sm">
                {values.storageImageOptimizationQuality}%
              </span>
            }
          />

          <div className="flex w-36 items-center gap-2">
            <NumberInput
              min={STORAGE_MIN_IMAGE_OPTIMIZATION_QUALITY}
              max={STORAGE_MAX_IMAGE_OPTIMIZATION_QUALITY}
              step={1}
              value={Number(values.storageImageOptimizationQuality)}
              disabled={
                !values.storageUploadEnabled ||
                !values.storageImageOptimizationEnabled
              }
              onChange={onImageOptimizationQualityChange}
            />
            <span className="text-xs text-muted-foreground">%</span>
          </div>
        </div>
      </Group>

      <Separator />

      <Group
        label={t('signedUrlsTtlLabel')}
        description={t('signedUrlsTtlDesc')}
      >
        <div className="flex items-center max-w-150 justify-between">
          <div className="flex items-center gap-2">
            <NumberInput
              className="border-input bg-background text-foreground h-8 w-28 rounded-md border px-2 text-sm"
              min={Math.ceil(STORAGE_MIN_SIGNED_URLS_TTL_SECONDS / 60)}
              max={Math.floor(STORAGE_MAX_SIGNED_URLS_TTL_SECONDS / 60)}
              step={1}
              value={Math.round(
                Number(values.storageSignedUrlsTtlSeconds) / 60
              )}
              onChange={onSignedUrlsTtlChange}
            />
            <span className="text-xs text-muted-foreground">
              {t('signedUrlsTtlUnit')}
            </span>
          </div>

          <div className="flex items-center gap-2">
            {SIGNED_URLS_TTL_PRESETS.map((preset) => (
              <Button
                key={preset.value}
                size="sm"
                variant="outline"
                data-value={preset.value}
                onClick={onSignedUrlsTtlPresetClick}
              >
                {preset.label}
              </Button>
            ))}
          </div>
        </div>
      </Group>
    </SettingsSection>
  );
});

export { Storage };
