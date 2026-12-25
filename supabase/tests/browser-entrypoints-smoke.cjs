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

    // Verify the checkout stays fail-closed even when a customer session exists.
    const checkout = await browser.newPage({ viewport: { width: 390, height: 844 } });
    await checkout.addInitScript(() => {
      sessionStorage.setItem("maaref_restaurant_checkout_cart", JSON.stringify({
        restaurantId: "10000000-0000-4000-8000-000000000010",
        restaurantName: "Fixture Restaurant",
        items: [{ itemId: "20000000-0000-4000-8000-000000000010", name: "Fixture Meal", quantity: 1, lineTotal: 75 }]
      }));
      window.__foodOrderRpcCalls = 0;
    });
    await checkout.route("https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2*", route =>
      route.fulfill({
        status: 200,
        contentType: "application/javascript",
        body: `window.supabase = { createClient: () => ({
          auth: { getSession: async () => ({ data: { session: { user: { id: "30000000-0000-4000-8000-000000000010" } } }, error: null }) },
          rpc: async () => { window.__foodOrderRpcCalls++; return { data: "unexpected", error: null }; }
        }) };`
      })
    );
    await checkout.route("https://unpkg.com/**", route =>
      route.fulfill({ status: 200, contentType: "application/javascript", body: "" })
    );
    const checkoutErrors = [];
    checkout.on("pageerror", error => checkoutErrors.push(error.message));
    await checkout.goto("http://127.0.0.1:4173/restaurant-checkout.html", {
      waitUntil: "domcontentloaded", timeout: 30000
    });
    await checkout.locator("#checkoutForm").waitFor({ state: "visible", timeout: 10000 });
    const confirmButton = checkout.locator("#confirmOrder");
    const isDisabled = await confirmButton.isDisabled();
    const initialStatus = await checkout.locator("#orderStatus").innerText();
    await checkout.locator("#checkoutForm").evaluate(form =>
      form.dispatchEvent(new Event("submit", { bubbles: true, cancelable: true }))
    );
    const rpcCalls = await checkout.evaluate(() => window.__foodOrderRpcCalls);
    const cartPreserved = await checkout.evaluate(() =>
      Boolean(sessionStorage.getItem("maaref_restaurant_checkout_cart"))
    );
    if (!isDisabled) failures.push("restaurant checkout: confirmation button was enabled while atomic release flag is off");
    if (!/متوقف مؤقتًا/.test(initialStatus)) failures.push("restaurant checkout: fail-closed notice was not shown to signed-in customer");
    if (rpcCalls !== 0) failures.push(`restaurant checkout: expected zero order RPC calls while gated, got ${rpcCalls}`);
    if (!cartPreserved) failures.push("restaurant checkout: cart was removed despite gated submission");
    if (checkoutErrors.length) failures.push("restaurant checkout page errors: " + checkoutErrors.join(" | "));
    results.push({
      path: "restaurant-checkout.html",
      scenario: "signed-in customer / atomic release disabled",
      confirmDisabled: isDisabled,
      rpcCalls,
      cartPreserved,
      pageErrors: checkoutErrors
    });
    await checkout.close();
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
