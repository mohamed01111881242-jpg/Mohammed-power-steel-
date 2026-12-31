import { defineConfig } from '@playwright/test';

const baseURL = process.env.MAAREF_PREVIEW_URL || 'https://d514850f-mohammed-power-steel.mohamed01111881242.workers.dev';

export default defineConfig({
  testDir: './tests',
  timeout: 45_000,
  expect: { timeout: 10_000 },
  fullyParallel: false,
  workers: 1,
  retries: 1,
  reporter: [['list']],
  use: {
    baseURL,
    browserName: 'chromium',
    headless: true,
    viewport: { width: 1365, height: 900 },
    ignoreHTTPSErrors: false,
    serviceWorkers: 'block',
    extraHTTPHeaders: { 'Cache-Control': 'no-cache', 'Pragma': 'no-cache' },
    trace: 'retain-on-failure',
    screenshot: 'only-on-failure'
  }
});
