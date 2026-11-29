import { defineConfig } from 'vitest/config';

// The suite shares one local Supabase; too many parallel files starve GoTrue admin calls in beforeAll.
export default defineConfig({
  test: {
    maxWorkers: 3,
    hookTimeout: 60_000,
    testTimeout: 30_000,
    fileParallelism: true,
  },
});
