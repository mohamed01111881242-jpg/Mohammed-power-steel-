import assert from "node:assert/strict";
import { chromium } from "playwright";

const baseUrl = (process.env.MAAREF_TEST_BASE_URL || "http://127.0.0.1:4173").replace(/\/$/, "");
const portals = [
  {
    name: "customer",
    path: "/customer.html",
    checks: async (page) => {
      const sessionTools = page.locator("#customerSessionTools");
      assert.equal(await sessionTools.getAttribute("hidden") !== null, true,
        "customer session tools must stay hidden without an authenticated session");
      const account = page.locator("#account");
      await account.locator("xpath=ancestor::details[1]").locator("summary").click();
      assert.equal(await page.locator("#authEmail").isVisible(), true, "customer email login field should be available");
      assert.equal(await page.locator("#signInEmailPassword").isVisible(), true, "customer sign-in button should be available");
    },
  },
  {
    name: "courier",
    path: "/courier.html",
    checks: async (page) => {
      assert.equal(await page.locator("#authCard").isVisible(), true, "courier sign-in card should be visible");
      assert.equal(await page.locator("#workspace").isVisible(), false,
        "courier workspace must stay hidden before authentication");
    },
  },
  {
    name: "admin",
    path: "/admin.html",
    checks: async (page) => {
      assert.equal(await page.locator("#cloudAuthCard").isVisible(), true, "admin sign-in card should be visible");
      assert.equal(await page.locator("#cloudOrgBox").isVisible(), false,
        "admin workspace must stay hidden before owner authorization");
      assert.equal(await page.locator("#adminEmail").isVisible(), true, "admin email field should be visible");
    },
  },
];

const browser = await chromium.launch({ headless: true });
let failures = 0;
const blockedWrites = [];
try {
  for (const viewport of [
    { name: "mobile", width: 390, height: 844, isMobile: true, hasTouch: true },
    { name: "desktop", width: 1365, height: 900, isMobile: false, hasTouch: false },
  ]) {
    for (const portal of portals) {
      const context = await browser.newContext({
        viewport: { width: viewport.width, height: viewport.height },
        isMobile: viewport.isMobile,
        hasTouch: viewport.hasTouch,
      });
      const page = await context.newPage();
      await page.route(/https:\/\/[^/]+\.supabase\.co\/.*/, async (route) => {
        const method = route.request().method();
        if (!["GET", "HEAD", "OPTIONS"].includes(method)) blockedWrites.push(portal.name + ":" + method + " " + route.request().url());
        await route.fulfill({
          status: method === "GET" || method === "HEAD" || method === "OPTIONS" ? 200 : 405,
          contentType: "application/json",
          body: method === "HEAD" ? "" : "[]",
        });
      });

      try {
        const response = await page.goto(baseUrl + portal.path, { waitUntil: "domcontentloaded", timeout: 45000 });
        assert.ok(response && response.ok(), portal.path + " should return a successful HTTP response");
        assert.equal(await page.locator("html").getAttribute("dir"), "rtl", portal.name + " page should be RTL");
        assert.ok((await page.title()).trim().length > 0, portal.name + " page should have a title");
        await portal.checks(page);
        console.log("PASS", viewport.name, portal.name, "initial unauthenticated state");
      } catch (error) {
        failures++;
        console.error("FAIL", viewport.name, portal.name, error.message);
      } finally {
        await context.close();
      }
    }
  }
  if (blockedWrites.length) {
    failures++;
    console.error("FAIL browser smoke attempted Supabase write requests:", blockedWrites);
  }
} finally {
  await browser.close();
}
if (failures) process.exitCode = 1;
else console.log("All six Chromium portal checks passed; Supabase writes were blocked.");
