import { chromium } from 'playwright';
import assert from 'node:assert/strict';
import { mkdirSync } from 'node:fs';

mkdirSync('artifacts', { recursive: true });

const browser = await chromium.launch({ headless: true });
const page = await browser.newPage({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 1 });
const pageErrors = [];
page.on('pageerror', error => pageErrors.push(error.message));

try {
  await page.goto('http://127.0.0.1:4173/customer.html', { waitUntil: 'domcontentloaded' });
  await page.locator('#searchInput').waitFor();
  await page.screenshot({ path: 'artifacts/maaref-customer-home-mobile-initial.png', fullPage: true });
  assert.equal(await page.locator('#searchInput').count(), 1, 'single search field must exist');
  assert.equal(await page.locator('#sectorButtons .sector').count(), 7, 'seven customer categories must be visible');
  assert.equal(await page.locator('#sectorButtons [aria-disabled="true"]').count(), 1, 'education must remain disabled until ready');
  assert.equal(await page.locator('#sectorButtons [data-sector="sports"]').count(), 0, 'sports must stay hidden until its acceptance gates pass');

  assert.equal(await page.locator('.market-bottom-nav a, .market-bottom-nav button').count(), 5, 'bottom navigation must have five destinations');
  assert.equal(await page.locator('#customerFoodHome').evaluate(el => el.open), true, 'restaurant discovery must be open on the home screen');
  const order = await page.evaluate(() => ['#sectorButtons', '.maaref-promo-banner', '#customerFoodHome', '#marketPromotions'].map(selector => document.querySelector(selector)?.getBoundingClientRect().top));
  assert.ok(order.every(Number.isFinite), 'all primary home sections must exist');
  assert.ok(order[0] < order[1] && order[1] < order[2] && order[2] < order[3], 'home order must be categories, promotion banner, restaurants, then marketplace offers');

  const headerBox = await page.locator('.maaref-market-header').boundingBox();
  assert.ok(headerBox && headerBox.height >= 120, 'mobile header must have the full approved two-row hierarchy');
  const firstTileBox = await page.locator('#sectorButtons .sector').first().boundingBox();
  assert.ok(firstTileBox && firstTileBox.height >= 95, 'service tiles must have a substantial, consistent touch target');
  const heroStyle = await page.locator('.maaref-promo-banner').evaluate(el => ({ display: getComputedStyle(el).display, height: el.getBoundingClientRect().height, columns: getComputedStyle(el).gridTemplateColumns.split(' ').length }));
  assert.equal(heroStyle.display, 'grid', 'food promotion must use a structured artwork layout');
  assert.equal(heroStyle.columns, 2, 'food promotion must balance copy and artwork in two columns');
  const heroActions = await page.locator('.hero-actions').evaluate(el => ({ columns: getComputedStyle(el).gridTemplateColumns.split(' ').length, height: el.getBoundingClientRect().height }));
  assert.equal(heroActions.columns, 2, 'mobile food banner actions must sit side by side like the approved reference');
  const heroAndNav = await page.evaluate(() => ({ heroBottom: document.querySelector('.maaref-promo-banner').getBoundingClientRect().bottom, navTop: document.querySelector('.market-bottom-nav').getBoundingClientRect().top }));
  assert.ok(heroAndNav.heroBottom <= heroAndNav.navTop + 1, 'first-screen promotion banner must not be covered by the fixed bottom navigation');
  assert.ok(heroStyle.height >= 185, 'food promotion must have enough real height for copy and actions');
  const mobileLayout = await page.evaluate(() => ({ viewport: document.documentElement.clientWidth, content: document.documentElement.scrollWidth }));
  assert.ok(mobileLayout.content <= mobileLayout.viewport + 1, 'mobile storefront must not overflow horizontally');
  assert.equal(await page.locator('.maaref-promo-art').isVisible(), true, 'food artwork must be visible');
  assert.equal(await page.locator('.maaref-burger-illustration i').count(), 5, 'food banner must render the layered burger artwork, not a placeholder emoji');
  assert.equal(await page.locator('.maaref-burger-chip').isVisible(), true, 'food artwork must include its compact offer label');
  const categoryGeometry = await page.locator('#sectorButtons .sector').evaluateAll(nodes => nodes.map(el => ({ width: el.getBoundingClientRect().width, height: el.getBoundingClientRect().height })));
  assert.ok(categoryGeometry.every(x => x.width > 65 && x.height >= 95), 'all category tiles must have consistent, comfortable mobile touch targets');
  assert.match(await page.locator('#customerFoodHome > summary').innerText(), /المطاعم والوجبات الأكثر طلبًا/, 'restaurant discovery must use the approved popular restaurants heading');
  const navPosition = await page.locator('.market-bottom-nav').evaluate(el => getComputedStyle(el).position);
  assert.equal(navPosition, 'fixed', 'five-item navigation must remain fixed to the bottom edge');
  assert.equal(await page.locator('#maarefAiWidget').isVisible(), false, 'floating assistant must not cover the approved storefront');
  await page.locator('#maarefSupportFab').waitFor({ state: 'attached' });
  assert.equal(await page.locator('#maarefSupportFab').isVisible(), false, 'support shortcut must not float over the approved storefront');
  assert.equal(await page.locator('#restaurantCartBar').evaluate(el => getComputedStyle(el).position), 'static', 'cart summary must stay in normal document flow and not cover content');
  const searchDirection = await page.locator('#searchInput').evaluate(el => ({ direction: getComputedStyle(el).direction, width: el.getBoundingClientRect().width, parentDisplay: getComputedStyle(el.parentElement).display, parentColumns: getComputedStyle(el.parentElement).gridTemplateColumns.split(' ').length }));
  assert.equal(searchDirection.direction, 'rtl', 'header search input must be right-to-left');
  assert.ok(searchDirection.width >= 180, 'header search must retain a usable input width on narrow phones');
  assert.equal(searchDirection.parentDisplay, 'grid', 'header search must use the compact aligned grid layout');
  assert.equal(searchDirection.parentColumns, 3, 'header search must reserve aligned icon, input, and action columns');
  const offerFilter = await page.locator('#marketPromotionFilters button.active').evaluate(el => ({ bg: getComputedStyle(el).backgroundColor, color: getComputedStyle(el).color }));
  assert.notEqual(offerFilter.bg, offerFilter.color, 'active offer filter must have readable contrast');
  const promoBox = await page.locator('.maaref-promo-banner').evaluate(el => {
    const box = el.getBoundingClientRect();
    const actions = el.querySelector('.hero-actions').getBoundingClientRect();
    return { boxBottom: box.bottom, actionsBottom: actions.bottom, height: box.height, overflow: getComputedStyle(el).overflow };
  });
  assert.ok(promoBox.actionsBottom <= promoBox.boxBottom + 1, 'promo actions must fit inside the banner without clipping');
  assert.ok(promoBox.height >= 210, 'mobile promo banner must provide enough height for copy and actions');
  const promoCta = await page.locator('.maaref-promo-banner .hero-actions a').first().evaluate(el => ({ bg: getComputedStyle(el).backgroundColor, color: getComputedStyle(el).color }));
  assert.notEqual(promoCta.bg, promoCta.color, 'primary promotion action must have readable contrast');
  assert.equal(await page.locator('#customerRequestFold').evaluate(el => el.open), false, 'long request form must stay collapsed on the discovery home');
  assert.equal(await page.locator('#customerCommunicationFold').evaluate(el => el.open), false, 'negotiation tools must stay collapsed until requested');
  const serviceOrder = await page.locator('#sectorButtons .sector').evaluateAll(nodes => nodes.slice(0, 4).map(n => n.innerText.trim()));
  assert.match(serviceOrder[0], /توصيل طلبات/, 'delivery must be the first service tile');
  assert.match(serviceOrder[1], /مطاعم ومطابخ/, 'restaurants must be the second service tile');
  assert.match(serviceOrder[2], /الباص/, 'bus must be the third service tile');
  assert.equal(await page.locator('body').innerText().then(t => t.includes('Customer mobile shopping flow v4')), false, 'stylesheet comments must not leak into the visible page');
  await page.locator('#customerRequestFold > summary').click();
  assert.equal(await page.locator('#customerRequestFold').evaluate(el => el.open), true, 'customer must still be able to expand the full request form');
  await page.locator('#customerRequestFold > summary').click();
  await page.locator('#moreServicesShortcut').click();
  assert.equal(await page.locator('#maarefMoreServicesDirectory').evaluate(el => el.open), true, 'More must open the additional services directory');
  assert.ok(await page.locator('#maarefMoreServicesDirectory a').count() >= 7, 'More must expose real service destinations');
  await page.locator('#searchInput').fill('مطعم تجريبي');
  await page.locator('#searchBtn').click();
  assert.equal(await page.locator('#restaurantSearch').inputValue(), 'مطعم تجريبي', 'header search must pass the query to restaurant discovery');
  assert.equal(await page.locator('#maarefMoreServicesDirectory').evaluate(el => el.open), true, 'search must not close the More services directory');
  await page.locator('#maarefMoreServicesDirectory > summary').click();
  await page.locator('#customerFoodHome > summary').click();
  
  const gridDisplay = await page.locator('#sectorButtons').evaluate(el => getComputedStyle(el).display);
  assert.equal(gridDisplay, 'grid', 'mobile categories must use a grid');
  const columns = await page.locator('#sectorButtons').evaluate(el => getComputedStyle(el).gridTemplateColumns.split(' ').length);
  assert.equal(columns, 4, 'mobile category grid must use four columns');
  const busGridEnd = await page.locator('#sectorButtons a[href="./bus.html"]').evaluate(el => getComputedStyle(el).gridColumnEnd);
  assert.equal(busGridEnd, 'auto', 'bus category must occupy one tile, not span the entire grid');

  const navDisplay = await page.locator('.market-bottom-nav').evaluate(el => getComputedStyle(el).display);
  assert.equal(navDisplay, 'grid', 'mobile bottom navigation must be visible');
  const restaurantColumns = await page.locator('#restaurantMenuList').evaluate(el => getComputedStyle(el).gridTemplateColumns.split(' ').length);
  assert.equal(restaurantColumns, 2, 'restaurant cards must use two columns on mobile');
  await page.locator('#maarefTempCourierLauncher').waitFor({ state: 'attached' });
  assert.equal(await page.locator('#maarefTempCourierLauncher').isVisible(), false, 'temporary courier must not float over the home screen');
  await page.locator('#maarefTempCourierCategory').click();
  assert.equal(await page.locator('#maarefTempCourierOverlay').evaluate(el => el.classList.contains('open')), true, 'temporary courier category must open the existing booking flow');
  await page.locator('#maarefTempCourierClose').click();

  await page.screenshot({ path: 'artifacts/maaref-customer-home-mobile.png', fullPage: true });
  await page.goto('http://127.0.0.1:4173/app.html', { waitUntil: 'domcontentloaded' });
  const frame = page.frameLocator('#maarefCustomer');
  await frame.locator('#searchInput').waitFor();
  assert.equal(await frame.locator('#sectorButtons .sector').count(), 7, 'Android app entry must open the refreshed customer storefront');

  // Cross-role design tokens must never overwrite page-level semantic danger colors.
  await page.setContent(`<!doctype html><html lang="ar" dir="rtl"><head>
    <base href="http://127.0.0.1:4173/">
    <style>:root{--red:#a43c35;--red2:#8f171e}</style>
    <link rel="stylesheet" href="./maaref-design-system.css">
  </head><body><main>Semantic color token regression</main></body></html>`);
  const semanticColors = await page.evaluate(() => ({
    red: getComputedStyle(document.documentElement).getPropertyValue('--red').trim(),
    red2: getComputedStyle(document.documentElement).getPropertyValue('--red2').trim(),
    danger: getComputedStyle(document.documentElement).getPropertyValue('--maaref-danger').trim()
  }));
  assert.equal(semanticColors.red, '#a43c35', 'global brand tokens must preserve page-level danger color');
  assert.equal(semanticColors.red2, '#8f171e', 'global brand tokens must preserve page-level strong danger color');
  assert.equal(semanticColors.danger, '#b4232a', 'design system must expose a dedicated danger token');

  assert.deepEqual(pageErrors, [], 'browser must not report uncaught page errors');
  console.log('PASS: official customer home layout, mobile navigation, gated categories, restaurant grid, and Android entry route.');
} finally {
  await browser.close();
}
