export type TDiskMetrics = {
  totalSpace: number;
  usedSpace: number;
  freeSpace: number;
  sharkordUsedSpace: number;
};

export type TPluginStorageUsage = {
  pluginId: string;
  fileCount: number;
  usedSpace: number;
  installed: boolean;
};

export type TBlockedUpload = {
  id: number;
  userId: number | null;
  userName: string | null;
  fileName: string;
  signature: string;
  createdAt: number;
};
