// allowedOrigins used to default to every origin, and a config.ini written then holds that
// value, which the file keeps over any new default. a value of exactly * is taken as that old
// default and dropped so the new one applies; an operator who wants it back sets it again,
// as the upgrade notes say
const closeOpenCorsDefault = (
  fileConfig: Record<string, unknown>
): Record<string, unknown> => {
  const { server } = fileConfig;

  if (!server || typeof server !== 'object') {
    return fileConfig;
  }

  const { allowedOrigins, ...rest } = server as Record<string, unknown>;
  const isOldDefault =
    allowedOrigins === '*' ||
    (Array.isArray(allowedOrigins) &&
      allowedOrigins.length === 1 &&
      allowedOrigins[0] === '*');

  if (!isOldDefault) {
    return fileConfig;
  }

  return { ...fileConfig, server: rest };
};

export { closeOpenCorsDefault };
