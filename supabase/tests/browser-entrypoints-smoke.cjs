const { chromium } = require(process.env.PLAYWRIGHT_MODULE);
const pages = [
  "index.html", "customer.html", "restaurant.html", "restaurant-checkout.html",
  "provider.html", "courier.html", "admin.html", "commercial-admin.html"
];
(async () => {
  const browser = await chromium.launch({ headless: true });
  const failures = [];
  const results = [];
  try {
    for (const path of pages) {
      const page = await browser.newPage();
      const pageErrors = [];
      page.on("pageerror", error => pageErrors.push(error.message));
      const response = await page.goto(`http://127.0.0.1:4173/${path}`, {
        waitUntil: "domcontentloaded", timeout: 30000
      });
      await page.waitForTimeout(700);
      const title = await page.title();
      const bodyTextLength = await page.locator("body").innerText().then(t => t.trim().length);
      const result = {
        path, status: response ? response.status() : null,
        title, bodyTextLength, pageErrors
      };
      results.push(result);
      if (!response || !response.ok()) failures.push(`${path}: HTTP ${result.status}`);
      if (bodyTextLength < 5) failures.push(`${path}: empty/near-empty body`);
      if (pageErrors.length) failures.push(`${path}: ${pageErrors.join(" | ")}`);
      await page.close();
    }
  } finally {
    await browser.close();
  }
  for (const result of results) console.log(JSON.stringify(result));
  if (failures.length) {
    console.error("Browser smoke failures:\n" + failures.join("\n"));
    process.exit(1);
  }
  console.log(`PASS: all ${pages.length} platform entrypoints loaded in Chromium without uncaught page errors.`);
})();
