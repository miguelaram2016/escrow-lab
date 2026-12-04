import {defineConfig} from '@playwright/test';

// CI installs Playwright's own Chromium; locally we reuse the installed Chrome to avoid a download.
export default defineConfig({
  testDir: './e2e',
  workers: 1,              // tests share one local chain; run them serially
  retries: 0,
  timeout: 60_000,
  expect: {timeout: 15_000},
  reporter: [['list'], ['html', {open: 'never'}]],
  // E2E_BROWSER=chrome (default, system Chrome) | chromium | firefox | webkit. One browser per run: they share one chain.
  use: {
    baseURL: 'http://127.0.0.1:3100', trace: 'retain-on-failure',
    ...(({chrome: {channel: process.env.CI ? undefined : 'chrome'}, chromium: {browserName: 'chromium'}, firefox: {browserName: 'firefox'}, webkit: {browserName: 'webkit'}} as const)[(process.env.E2E_BROWSER ?? 'chrome') as 'chrome']),
  },
  webServer: {command: 'node e2e/server.mjs', url: 'http://127.0.0.1:3100', timeout: 240_000, reuseExistingServer: false, gracefulShutdown: {signal: 'SIGTERM', timeout: 5000}},
});
