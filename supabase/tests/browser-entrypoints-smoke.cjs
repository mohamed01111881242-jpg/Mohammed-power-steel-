const { chromium } = require(process.env.PLAYWRIGHT_MODULE);
const pages = [
  "index.html", "customer.html", "restaurant.html", "restaurant-checkout.html",
  "provider.html", "courier.html", "admin.html", "commercial-admin.html"
];
const viewports = [
  { name: "desktop", width: 1365, height: 900 },
  { name: "mobile", width: 390, height: 844 }
];
(async () => {
  const browser = await chromium.launch({ headless: true });
  const failures = [];
  const results = [];
  try {
    for (const path of pages) {
      for (const viewport of viewports) {
        const page = await browser.newPage({ viewport: { width: viewport.width, height: viewport.height } });
        const pageErrors = [];
        const localAssetFailures = [];
        page.on("pageerror", error => pageErrors.push(error.message));
        page.on("requestfailed", request => {
          if (request.url().startsWith("http://127.0.0.1:4173/")) {
            localAssetFailures.push(request.url() + " :: " + (request.failure()?.errorText || "failed"));
          }
        });
        page.on("response", response => {
          const url = response.url();
          if (url.startsWith("http://127.0.0.1:4173/") &&
              response.status() >= 400 &&
              url !== `http://127.0.0.1:4173/${path}`) {
            localAssetFailures.push(url + " :: HTTP " + response.status());
          }
        });
        const response = await page.goto(`http://127.0.0.1:4173/${path}`, {
          waitUntil: "domcontentloaded", timeout: 30000
        });
        await page.waitForTimeout(500);
        const title = await page.title();
        const bodyTextLength = await page.locator("body").innerText().then(t => t.trim().length);
        const dimensions = await page.evaluate(() => ({
          viewportWidth: document.documentElement.clientWidth,
          documentWidth: document.documentElement.scrollWidth,
          bodyWidth: document.body.scrollWidth
        }));
        const horizontalOverflow = dimensions.documentWidth > dimensions.viewportWidth + 1;
        const result = {
          path, viewport: viewport.name, status: response ? response.status() : null,
          title, bodyTextLength, dimensions, horizontalOverflow, pageErrors, localAssetFailures
        };
        results.push(result);
        if (!response || !response.ok()) failures.push(`${path} (${viewport.name}): HTTP ${result.status}`);
        if (bodyTextLength < 5) failures.push(`${path} (${viewport.name}): empty/near-empty body`);
        if (pageErrors.length) failures.push(`${path} (${viewport.name}): ${pageErrors.join(" | ")}`);
        if (localAssetFailures.length) failures.push(`${path} (${viewport.name}) local assets: ${localAssetFailures.join(" | ")}`);
        if (horizontalOverflow) failures.push(`${path} (${viewport.name}): horizontal overflow ${dimensions.documentWidth}px > ${dimensions.viewportWidth}px`);
        await page.close();
      }
    }
  } finally {
    await browser.close();
  }
  for (const result of results) console.log(JSON.stringify(result));
  if (failures.length) {
    console.error("Browser smoke failures:\\n" + failures.join("\\n"));
    process.exit(1);
  }
  console.log(`PASS: all ${pages.length} platform entrypoints loaded at desktop and mobile sizes without uncaught page errors, missing local assets, or horizontal overflow.`);
})();
