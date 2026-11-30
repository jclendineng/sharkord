import { describe, expect, test } from 'bun:test';
import { ACTIVITY_LOG_CATEGORIES, ActivityLogType } from '../logs';

describe('ACTIVITY_LOG_CATEGORIES', () => {
  // a type left out never shows under any filter on the activity log screen
  test('should put every entry type in exactly one category', () => {
    const grouped: string[] = Object.values(ACTIVITY_LOG_CATEGORIES).flat();

    expect([...grouped].sort()).toEqual(Object.values(ActivityLogType).sort());
  });
});
