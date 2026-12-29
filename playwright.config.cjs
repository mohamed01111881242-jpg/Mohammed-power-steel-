const { defineConfig } = require('@playwright/test');

module.exports = defineConfig({
  testDir: './supabase/tests',
  testMatch: 'support-ui.spec.cjs',
  fullyParallel: false,
  retries: 0,
  reporter: 'line',
  use: {
    baseURL: process.env.PLAYWRIGHT_TEST_BASE_URL || 'http://127.0.0.1:4173',
    browserName: 'chromium',
    headless: true,
    viewport: { width: 1280, height: 800 }
  },
  webServer: {
    command: 'python3 -m http.server 4173 --bind 127.0.0.1',
    url: 'http://127.0.0.1:4173/support.html',
    reuseExistingServer: !process.env.CI,
    timeout: 30000
  }
});
