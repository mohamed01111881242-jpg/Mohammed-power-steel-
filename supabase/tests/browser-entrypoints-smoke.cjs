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

    // Exercise public menu rendering with hostile fixture strings and unsafe URLs.
    const publicMenu = await browser.newPage({ viewport: { width: 390, height: 844 } });
    const hostileText = '<img src=x onerror="window.__menuXss=1">';
    const publicFixture = {
      brand_name: hostileText,
      primary_color: 'red;background:url(javascript:alert(1))',
      accent_color: '#123',
      logo_url: 'javascript:alert(2)',
      restaurants: [{
        name: '<svg onload="window.__menuXss=2">Fixture Venue</svg>',
        city: 'Test City',
        phone: hostileText,
        menu: [{
          name: '<script>window.__menuXss=3</script>',
          description: hostileText,
          category: '<b>Hot</b>',
          price_egp: 45,
          image_url: 'javascript:alert(4)',
          price_options: [{ name: hostileText, price: 55 }],
          addons: [{ name: '<iframe srcdoc=\"<script>window.__menuXss=5</script>\">', price: 7 }]
        }]
      }]
    };
    const publicFixtureJson = JSON.stringify(publicFixture);
    const publicMenuErrors = [];
    publicMenu.on("pageerror", error => publicMenuErrors.push(error.message));
    await publicMenu.route("https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2*", route =>
      route.fulfill({
        status: 200,
        contentType: "application/javascript",
        body: `window.supabase = { createClient: () => ({
          auth: {
            getSession: async () => ({ data: { session: null }, error: null }),
            onAuthStateChange: () => ({ data: { subscription: { unsubscribe: () => {} } } })
          },
          rpc: async () => ({ data: ${publicFixtureJson}, error: null })
        }) };`
      })
    );
    await publicMenu.route("https://cdn.jsdelivr.net/npm/qrcode@1.5.4/**", route =>
      route.fulfill({ status: 200, contentType: "application/javascript", body: "" })
    );
    await publicMenu.goto("http://127.0.0.1:4173/restaurant.html?menu=fixture", {
      waitUntil: "domcontentloaded", timeout: 30000
    });
    await publicMenu.locator("#publicMenuRoot h1").waitFor({ state: "visible", timeout: 10000 });
    const publicMenuResult = await publicMenu.evaluate(() => {
      const root = document.querySelector("#publicMenuRoot");
      return {
        brand: root.querySelector("h1")?.textContent || "",
        venue: root.querySelector("h2")?.textContent || "",
        item: root.querySelector("h3")?.textContent || "",
        activeElements: root.querySelectorAll("img,svg,script,iframe").length,
        brandColor: root.style.getPropertyValue("--public-brand").trim(),
        accentColor: root.style.getPropertyValue("--public-accent").trim(),
        xss: window.__menuXss || 0,
        html: root.innerHTML
      };
    });
    if (publicMenuResult.brand !== hostileText) failures.push("public menu: hostile brand label was not rendered as inert text");
    if (!publicMenuResult.venue.includes("Fixture Venue")) failures.push("public menu: hostile venue label was not rendered as inert text");
    if (!publicMenuResult.item.includes("window.__menuXss=3")) failures.push("public menu: hostile item label was not rendered as inert text");
    if (publicMenuResult.activeElements !== 0) failures.push("public menu: unsafe fixture data created executable/media elements");
    if (publicMenuResult.brandColor !== "#176b4a" || publicMenuResult.accentColor !== "#d5a94e") failures.push("public menu: invalid brand colors were not replaced with safe defaults");
    if (publicMenuResult.xss !== 0) failures.push("public menu: hostile fixture data executed script");
    if (publicMenuResult.html.includes(hostileText)) failures.push("public menu: raw hostile HTML appeared in rendered markup");
    if (publicMenuErrors.length) failures.push("public menu page errors: " + publicMenuErrors.join(" | "));
    results.push({
      path: "restaurant.html?menu=fixture",
      scenario: "hostile public menu content / unsafe image URLs",
      activeElements: publicMenuResult.activeElements,
      brandColor: publicMenuResult.brandColor,
      accentColor: publicMenuResult.accentColor,
      xss: publicMenuResult.xss,
      pageErrors: publicMenuErrors
    });
    await publicMenu.close();

    // Exercise the restaurant menu editor with a disposable authenticated UI fixture.
    const restaurantEditor = await browser.newPage({ viewport: { width: 1365, height: 900 } });
    const editorErrors = [];
    restaurantEditor.on("pageerror", error => editorErrors.push(error.message));
    await restaurantEditor.route("https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2*", route =>
      route.fulfill({
        status: 200,
        contentType: "application/javascript",
        body: `window.supabase = { createClient: () => ({
          auth: {
            getSession: async () => ({ data: { session: { user: { id: "30000000-0000-4000-8000-000000000020" } } }, error: null }),
            onAuthStateChange: () => ({})
          },
          rpc: async (name) => {
            const fixtures = {
              restaurant_menu_management_status: { can_manage_menu: true },
              list_restaurant_orders: [],
              get_restaurant_dashboard_metrics: { daily: [] },
              get_restaurant_weekly_hours: [],
              get_restaurant_pickup_location: null,
              list_restaurant_delivery_company_options: [],
              list_restaurant_delivery_partners: [],
              commercial_tenant_my_companies: []
            };
            return { data: Object.prototype.hasOwnProperty.call(fixtures, name) ? fixtures[name] : null, error: null };
          },
          from: (table) => {
            const builder = {
              select() { return this; }, eq() { return this; }, order() { return this; },
              insert(row) { if (table === "restaurant_menu_items") window.__menuSavedRow = row; return this; },
              update() { return this; }, delete() { return this; },
              then(resolve, reject) {
                const data = table === "memberships" ? [{
                  organization_id: "10000000-0000-4000-8000-000000000020",
                  member_role: "owner",
                  organizations: { id: "10000000-0000-4000-8000-000000000020", name: "Fixture Restaurant", account_type: "restaurant", city: "Cairo" }
                }] : [];
                return Promise.resolve({ data, error: null }).then(resolve, reject);
              }
            };
            return builder;
          }
        }) };`
      })
    );
    await restaurantEditor.route("http://127.0.0.1:4173/maaref-notifications.js*", route =>
      route.fulfill({ status: 200, contentType: "application/javascript", body: "" })
    );
    await restaurantEditor.route("https://cdn.jsdelivr.net/npm/qrcode@1.5.4/**", route =>
      route.fulfill({ status: 200, contentType: "application/javascript", body: "" })
    );
    await restaurantEditor.goto("http://127.0.0.1:4173/restaurant.html", {
      waitUntil: "domcontentloaded", timeout: 30000
    });
    await restaurantEditor.locator("#app:not(.hidden)").waitFor({ state: "visible", timeout: 10000 });
    await restaurantEditor.locator('button[data-page="menu"]').click();
    await restaurantEditor.locator("#menuForm").waitFor({ state: "visible", timeout: 10000 });
    await restaurantEditor.locator("#menuName").fill("وجبة اختبار");
    await restaurantEditor.locator("#menuCategory").fill("وجبات");
    await restaurantEditor.locator("#menuPrice").fill("75");
    await restaurantEditor.locator("#menuOptions").fill("صغير: ٨٠٫٥\nكبير: ١٢٠");
    await restaurantEditor.locator("#menuAddons").fill("جبنة: ١٥\nصوص: ١٠");
    await restaurantEditor.locator("#saveMenu").click();
    await restaurantEditor.waitForFunction(() => window.__menuSavedRow?.name === "وجبة اختبار", null, { timeout: 10000 });
    const savedMenuRow = await restaurantEditor.evaluate(() => window.__menuSavedRow);
    if (savedMenuRow.organization_id !== "10000000-0000-4000-8000-000000000020") failures.push("restaurant menu editor: saved item was not scoped to the selected restaurant");
    if (savedMenuRow.price_options?.[0]?.price !== 80.5 || savedMenuRow.price_options?.[1]?.price !== 120) failures.push("restaurant menu editor: Arabic numerals/decimal sizes were not parsed correctly");
    if (savedMenuRow.addons?.[0]?.price !== 15 || savedMenuRow.addons?.[1]?.price !== 10) failures.push("restaurant menu editor: Arabic addon prices were not parsed correctly");
    if (editorErrors.length) failures.push("restaurant menu editor page errors: " + editorErrors.join(" | "));
    results.push({
      path: "restaurant.html",
      scenario: "owner adds menu item with Arabic size/add-on prices",
      organizationScoped: savedMenuRow.organization_id === "10000000-0000-4000-8000-000000000020",
      parsedSizes: savedMenuRow.price_options,
      parsedAddons: savedMenuRow.addons,
      pageErrors: editorErrors
    });
    await restaurantEditor.close();

    // Exercise restaurant delivery partner management with disposable authenticated fixtures.
    const partnerManager = await browser.newPage({ viewport: { width: 1365, height: 900 } });
    const partnerErrors = [];
    const partnerDialogs = [];
    partnerManager.on("pageerror", error => partnerErrors.push(error.message));
    partnerManager.on("dialog", async dialog => {
      partnerDialogs.push({ type: dialog.type(), message: dialog.message() });
      await dialog.accept();
    });
    await partnerManager.route("https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2*", route =>
      route.fulfill({
        status: 200,
        contentType: "application/javascript",
        body: `window.__partnerRpcCalls = [];
          window.__linkedPartners = [];
          window.supabase = { createClient: () => ({
            auth: {
              getSession: async () => ({ data: { session: { user: { id: "30000000-0000-4000-8000-000000000040" } } }, error: null }),
              onAuthStateChange: () => ({})
            },
            rpc: async (name, args) => {
              window.__partnerRpcCalls.push({ name, args });
              const fixtures = {
                restaurant_menu_management_status: { can_manage_menu: true },
                list_restaurant_orders: [],
                get_restaurant_dashboard_metrics: { daily: [] },
                get_restaurant_weekly_hours: [],
                get_restaurant_pickup_location: null,
                list_restaurant_delivery_company_options: [{
                  delivery_organization_id: "50000000-0000-4000-8000-000000000040",
                  company_name: "شركة توصيل الاختبار",
                  coverage_cities: ["القاهرة"]
                }],
                list_restaurant_delivery_partners: window.__linkedPartners,
                commercial_tenant_my_companies: []
              };
              if (name === "save_restaurant_delivery_partner") {
                window.__linkedPartners = [{
                  partner_id: "60000000-0000-4000-8000-000000000040",
                  delivery_organization_id: args.p_delivery_organization_id,
                  company_name: "شركة توصيل الاختبار",
                  city: "القاهرة",
                  priority: args.p_priority,
                  is_active: args.p_is_active
                }];
                return { data: true, error: null };
              }
              if (name === "remove_restaurant_delivery_partner") {
                window.__linkedPartners = [];
                return { data: true, error: null };
              }
              return { data: Object.prototype.hasOwnProperty.call(fixtures, name) ? fixtures[name] : null, error: null };
            },
            from: (table) => ({
              select() { return this; }, eq() { return this; }, order() { return this; },
              then(resolve, reject) {
                const data = table === "memberships" ? [{
                  organization_id: "10000000-0000-4000-8000-000000000040",
                  member_role: "owner",
                  organizations: { id: "10000000-0000-4000-8000-000000000040", name: "مطعم اختبار الشركاء", account_type: "restaurant", city: "Cairo" }
                }] : [];
                return Promise.resolve({ data, error: null }).then(resolve, reject);
              }
            })
          }) };`
      })
    );
    await partnerManager.route("http://127.0.0.1:4173/maaref-notifications.js*", route =>
      route.fulfill({ status: 200, contentType: "application/javascript", body: "" })
    );
    await partnerManager.route("https://cdn.jsdelivr.net/npm/qrcode@1.5.4/**", route =>
      route.fulfill({ status: 200, contentType: "application/javascript", body: "" })
    );
    await partnerManager.goto("http://127.0.0.1:4173/restaurant.html", {
      waitUntil: "domcontentloaded", timeout: 30000
    });
    await partnerManager.locator("#app:not(.hidden)").waitFor({ state: "visible", timeout: 10000 });
    await partnerManager.locator('[data-page="orders"]').click();
    await partnerManager.locator("#orders.active").waitFor({ state: "visible", timeout: 10000 });
    await partnerManager.locator("#deliveryPartnerSelect option[value='50000000-0000-4000-8000-000000000040']").waitFor({ state: "attached", timeout: 10000 });
    await partnerManager.locator("#deliveryPartnerSelect").selectOption("50000000-0000-4000-8000-000000000040");
    await partnerManager.locator("#deliveryPartnerPriority").fill("3");
    await partnerManager.locator("#addDeliveryPartner").click();
    await partnerManager.locator("#deliveryPartnersList").getByText("شركة توصيل الاختبار").waitFor({ state: "visible", timeout: 10000 });
    const savedPartner = await partnerManager.evaluate(() => ({
      calls: window.__partnerRpcCalls,
      linked: window.__linkedPartners
    }));
    const saveCall = savedPartner.calls.find(call => call.name === "save_restaurant_delivery_partner");
    if (!saveCall) failures.push("restaurant delivery partners: save RPC was not called");
    if (saveCall?.args?.p_restaurant_organization_id !== "10000000-0000-4000-8000-000000000040") failures.push("restaurant delivery partners: save RPC was not scoped to the selected restaurant");
    if (saveCall?.args?.p_delivery_organization_id !== "50000000-0000-4000-8000-000000000040" || saveCall?.args?.p_priority !== 3 || saveCall?.args?.p_is_active !== true) failures.push("restaurant delivery partners: save RPC arguments did not preserve selected company, priority, and active state");
    const removeButton = partnerManager.locator('[data-remove-partner="60000000-0000-4000-8000-000000000040"]');
    await removeButton.waitFor({ state: "visible", timeout: 10000 });
    await removeButton.click();
    await partnerManager.locator("#deliveryPartnersList").getByText("شركة توصيل الاختبار").waitFor({ state: "hidden", timeout: 10000 });
    const partnerResult = await partnerManager.evaluate(() => ({
      calls: window.__partnerRpcCalls,
      linkedCount: window.__linkedPartners.length,
      restaurantId: "10000000-0000-4000-8000-000000000040"
    }));
    const removeCall = partnerResult.calls.find(call => call.name === "remove_restaurant_delivery_partner");
    if (!removeCall) failures.push("restaurant delivery partners: remove RPC was not called");
    if (removeCall?.args?.p_restaurant_organization_id !== partnerResult.restaurantId) failures.push("restaurant delivery partners: remove RPC was not scoped to the selected restaurant");
    if (removeCall?.args?.p_partner_id !== "60000000-0000-4000-8000-000000000040") failures.push("restaurant delivery partners: remove RPC used the wrong partner id");
    if (partnerResult.linkedCount !== 0) failures.push("restaurant delivery partners: linked partner remained visible after successful removal");
    if (partnerErrors.length) failures.push("restaurant delivery partners page errors: " + partnerErrors.join(" | "));
    results.push({
      path: "restaurant.html",
      scenario: "restaurant owner lists, adds, and removes a delivery company partner",
      saveArgs: saveCall?.args || null,
      removeArgs: removeCall?.args || null,
      linkedCountAfterRemoval: partnerResult.linkedCount,
      dialogs: partnerDialogs,
      pageErrors: partnerErrors
    });
    await partnerManager.close();

    // Exercise tenant menu QR generation, PNG download, and print flow with disposable tenant fixtures.
    const qrContext = await browser.newContext({ viewport: { width: 390, height: 844 }, acceptDownloads: true });
    await qrContext.addInitScript(() => {
      window.__printInvoked = false;
      window.print = () => { window.__printInvoked = true; };
    });
    const qrManager = await qrContext.newPage();
    const qrErrors = [];
    qrManager.on("pageerror", error => qrErrors.push(error.message));
    await qrManager.addInitScript(() => {
      window.__qrCanvasUrl = null;
      window.__qrDownloadUrl = null;
      window.__printedQr = false;
      window.QRCode = {
        toCanvas: (canvas, url, options, callback) => {
          window.__qrCanvasUrl = url;
          const context = canvas.getContext("2d");
          context.fillStyle = "#211f1d";
          context.fillRect(8, 8, 24, 24);
          callback(null);
        },
        toDataURL: (url, options, callback) => callback(null, "data:image/png;base64,aGVsbG8=")
      };
      const originalCreateElement = document.createElement.bind(document);
      document.createElement = (tagName, options) => {
        const element = originalCreateElement(tagName, options);
        if (String(tagName).toLowerCase() === "a") {
          const originalClick = element.click.bind(element);
          element.click = () => { window.__qrDownloadUrl = element.href; originalClick(); };
        }
        return element;
      };
    });
    await qrManager.route("https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2*", route =>
      route.fulfill({
        status: 200, contentType: "application/javascript",
        body: `window.supabase = { createClient: () => ({
          auth: {
            getSession: async () => ({ data: { session: { user: { id: "30000000-0000-4000-8000-000000000030" } } }, error: null }),
            onAuthStateChange: () => ({})
          },
          rpc: async (name) => {
            const fixtures = {
              commercial_tenant_my_companies: [{ tenant_id: "40000000-0000-4000-8000-000000000030" }],
              commercial_tenant_dashboard: {
                tenant_id: "40000000-0000-4000-8000-000000000030",
                mapped_organization_id: "10000000-0000-4000-8000-000000000030",
                legal_name: "QR Fixture",
                can_manage_profile: true,
                can_manage_restaurants: false,
                branding: { brand_name: "QR Fixture", public_enabled: true, public_slug: "qr-fixture", custom_domain: null, custom_domain_status: null }
              },
              commercial_tenant_restaurant_branches_readonly: { branches: [] },
              restaurant_menu_management_status: { can_manage_menu: true },
              list_restaurant_orders: [],
              get_restaurant_dashboard_metrics: { daily: [] },
              get_restaurant_weekly_hours: [],
              get_restaurant_pickup_location: null,
              list_restaurant_delivery_company_options: [],
              list_restaurant_delivery_partners: []
            };
            return { data: Object.prototype.hasOwnProperty.call(fixtures, name) ? fixtures[name] : null, error: null };
          },
          from: (table) => ({
            select() { return this; }, eq() { return this; }, order() { return this; },
            then(resolve, reject) {
              const data = table === "memberships" ? [{
                organization_id: "10000000-0000-4000-8000-000000000030",
                member_role: "owner",
                organizations: { id: "10000000-0000-4000-8000-000000000030", name: "QR Fixture", account_type: "restaurant", city: "Cairo" }
              }] : [];
              return Promise.resolve({ data, error: null }).then(resolve, reject);
            }
          })
        }) };`
      })
    );
    await qrManager.route("https://cdn.jsdelivr.net/npm/qrcode@1.5.4/**", route =>
      route.fulfill({
        status: 200, contentType: "application/javascript",
        body: `window.QRCode = {
          toCanvas: (canvas, url, options, callback) => {
            window.__qrCanvasUrl = url;
            const context = canvas.getContext("2d");
            context.fillStyle = "#211f1d";
            context.fillRect(8, 8, 24, 24);
            callback(null);
          },
          toDataURL: (url, options, callback) => callback(null, "data:image/png;base64,aGVsbG8=")
        };`
      })
    );
    await qrManager.route("http://127.0.0.1:4173/maaref-notifications.js*", route =>
      route.fulfill({ status: 200, contentType: "application/javascript", body: "" })
    );
    await qrManager.goto("http://127.0.0.1:4173/restaurant.html", {
      waitUntil: "domcontentloaded", timeout: 30000
    });
    await qrManager.locator("#app:not(.hidden)").waitFor({ state: "visible", timeout: 10000 });
    await qrManager.locator('button[data-page="brand"]').click();
    await qrManager.waitForFunction(() => window.__qrCanvasUrl !== null, null, { timeout: 10000 });
    const expectedQrUrl = await qrManager.evaluate(() => window.__qrCanvasUrl);
    const qrButtons = {
      downloadDisabled: await qrManager.locator("#downloadMenuQr").isDisabled(),
      printDisabled: await qrManager.locator("#printMenuQr").isDisabled()
    };
    const downloadPromise = qrManager.waitForEvent("download", { timeout: 10000 });
    await qrManager.locator("#downloadMenuQr").click();
    const download = await downloadPromise;
    const downloadedFilename = download.suggestedFilename();
    const downloadUrl = await qrManager.evaluate(() => window.__qrDownloadUrl);
    const popupPromise = qrManager.waitForEvent("popup", { timeout: 10000 });
    await qrManager.locator("#printMenuQr").click();
    const printPopup = await popupPromise;
    await printPopup.waitForLoadState("domcontentloaded").catch(() => {});
    const printTitle = await printPopup.title();
    const printImagePresent = await printPopup.locator("img").count();
    const printHeading = await printPopup.locator("h1").innerText().catch(() => "");
    const printInvoked = await printPopup.evaluate(() => window.__printInvoked === true);
    if (!expectedQrUrl.includes("restaurant.html?menu=qr-fixture")) failures.push("tenant QR: generated QR did not encode the published menu URL");
    if (qrButtons.downloadDisabled || qrButtons.printDisabled) failures.push("tenant QR: download/print controls remained disabled for a published menu");
    if (downloadedFilename !== "maaref-menu-qr.png" || !String(downloadUrl).startsWith("data:image/png")) failures.push("tenant QR: PNG download did not produce the expected named image");
    if (printTitle !== "QR المنيو" || printImagePresent !== 1 || !printHeading.includes("QR Fixture")) failures.push("tenant QR: print view did not contain the branded QR image and heading");
    if (!printInvoked) failures.push("tenant QR: print action did not invoke the browser print API");
    if (qrErrors.length) failures.push("tenant QR page errors: " + qrErrors.join(" | "));
    results.push({
      path: "restaurant.html",
      scenario: "published tenant QR generation, PNG download, and print preview",
      encodedPublishedUrl: expectedQrUrl,
      downloadedFilename,
      printTitle,
      printImagePresent,
      printHeading,
      printInvoked,
      pageErrors: qrErrors
    });
    await printPopup.close();
    await qrManager.close();
    await qrContext.close();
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
