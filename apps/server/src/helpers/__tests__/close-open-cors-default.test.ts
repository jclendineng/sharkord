import { describe, expect, test } from 'bun:test';
import { parse } from 'ini';
import { closeOpenCorsDefault } from '../close-open-cors-default';

describe('closeOpenCorsDefault', () => {
  test('should drop the old default of every origin as an older server wrote it', () => {
    const fileConfig = closeOpenCorsDefault(
      parse('[server]\nport=4991\nallowedOrigins[]=*\n')
    );

    expect(fileConfig.server).toEqual({ port: '4991' });
  });

  test('should drop every origin written as a plain value', () => {
    const fileConfig = closeOpenCorsDefault(
      parse('[server]\nallowedOrigins=*\n')
    );

    expect(fileConfig.server).toEqual({});
  });

  test('should keep origins an operator listed', () => {
    const fileConfig = parse(
      '[server]\nallowedOrigins[]=https://a.example\nallowedOrigins[]=*\n'
    );

    expect(closeOpenCorsDefault(fileConfig)).toBe(fileConfig);
  });

  test('should leave a file without a server section alone', () => {
    const fileConfig = parse('[push]\nrelayUrl=https://relay.example\n');

    expect(closeOpenCorsDefault(fileConfig)).toBe(fileConfig);
  });
});
