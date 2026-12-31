import { chromium } from 'playwright';
import assert from 'node:assert/strict';
import fs from 'node:fs';

const nativeWorkflow = fs.readFileSync('.github/workflows/build-marsoul-apk.yml', 'utf8');
const courierHtml = fs.readFileSync('marsoul.html', 'utf8');
assert.match(nativeWorkflow, /WebViewCompat\.addWebMessageListener/, 'Native bridge must use origin-restricted WebMessageListener');
assert.match(nativeWorkflow, /singleton\(TRUSTED_ORIGIN\)/, 'Native bridge must use an exact trusted-origin allowlist');
assert.match(nativeWorkflow, /!isMainFrame \|\| !isTrustedOrigin\(sourceOrigin\)/, 'Native bridge must reject untrusted and subframe messages');
assert.doesNotMatch(nativeWorkflow, /addJavascriptInterface|@JavascriptInterface/, 'Unrestricted JavaScript interfaces are forbidden');
assert.match(courierHtml, /MaarefMarsoulNative\?\.postMessage/, 'Courier page must use the restricted message bridge');
assert.match(nativeWorkflow, /TRUSTED_ORIGIN = \"https:\/\/localhost\"/, 'Only the Capacitor local HTTPS origin may access the native bridge');
assert.match(nativeWorkflow, /\"localhost\"\.equals\(origin\.getHost\(\)\)/, 'Native bridge must validate the exact host');
assert.match(nativeWorkflow, /origin\.getUserInfo\(\) == null/, 'Native bridge must reject user-info URL tricks');
assert.match(nativeWorkflow, /accessToken\.length\(\) > 16384/, 'Native bridge must bound access-token input');
assert.match(nativeWorkflow, /refreshToken\.length\(\) > 4096/, 'Native bridge must bound refresh-token input');
assert.match(nativeWorkflow, /reply\.postMessage\(response\.toString\(\)\)/, 'Native bridge must return a structured asynchronous response');
assert.match(nativeWorkflow, /androidx\.webkit:webkit:1\.12\.1/, 'Build must include AndroidX WebKit message-listener support');

const base = process.env.MAAREF_PREVIEW_URL || 'http://127.0.0.1:4173';
fs.mkdirSync('artifacts', { recursive: true });
const browser = await chromium.launch({ headless: true });
const errors = [];
try {
  const page = await browser.newPage({ viewport: { width: 390, height: 844 }, deviceScaleFactor: 1 });
  page.on('pageerror', error => errors.push(error.message));
  await page.route('https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2', route => route.fulfill({
    status: 200,
    contentType: 'application/javascript',
    body: `window.__signupCalls=0;window.__signupEmail='';window.supabase={createClient:()=>({auth:{getSession:async()=>({data:{session:null}}),onAuthStateChange:()=>({data:{subscription:{unsubscribe(){}}}}),signInWithPassword:async()=>({data:null,error:{message:'mock'}}),signUp:async({email})=>{window.__signupCalls++;window.__signupEmail=email;if(email==='offline@example.com')throw new Error('offline mock');if(email==='duplicate@example.com')return {data:{user:null},error:{code:'user_already_exists',message:'User already registered'}};return {data:{user:{email}},error:null}},signOut:async()=>({})},rpc:async()=>({data:[],error:null}),storage:{from:()=>({createSignedUrl:async()=>({data:null,error:null})})}})};`
  }));
  await page.goto(base + '/marsoul.html', { waitUntil: 'domcontentloaded' });
  await page.locator('#login').waitFor();
  assert.equal(await page.locator('#auth').isVisible(), true, 'Courier login must be the initial screen');
  assert.equal(await page.locator('#register').isVisible(), false, 'Registration wizard must remain hidden until requested');
  await page.screenshot({ path: 'artifacts/marsoul-courier-login.png', fullPage: true });
  await page.locator('#showRegister').click();
  assert.equal(await page.locator('#register').isVisible(), true, 'Signup wizard must open from the login screen');
  assert.equal(await page.locator('#regStep1').isVisible(), true, 'Account and email-verification step must be visible first');
  assert.equal(await page.locator('#sendPhoneOtp').count(), 0, 'Paid phone OTP control must be removed');
  assert.equal(await page.locator('#verifyPhoneOtp').count(), 0, 'Paid phone OTP verification control must be removed');
  assert.equal(await page.locator('#submitRegistration').isDisabled(), true, 'Application cannot be submitted before verification');
  await page.locator('[data-reg-next="2"]').click();
  assert.match(await page.locator('#registerMessage').textContent(), /أنشئ حساب الدخول أو سجّل الدخول أولًا/, 'Wizard must block personal-data step before account login');
  assert.equal(await page.locator('#regStep2').isVisible(), false, 'Blocked step must not open');
  await page.screenshot({ path: 'artifacts/marsoul-courier-signup-gate.png', fullPage: true });
  await page.locator('#registerEmail').fill('not-an-email');
  await page.locator('#registerPassword').fill('12345678');
  await page.locator('#createAccount').click();
  assert.match(await page.locator('#registerMessage').textContent(), /صيغة البريد الإلكتروني غير صحيحة/, 'Malformed email must show an email-specific validation message');
  assert.equal(await page.evaluate(() => window.__signupCalls), 0, 'Malformed email must not call Supabase Auth');
  await page.locator('#registerEmail').fill('driver@example.com\u200f');
  await page.locator('#registerPassword').fill('1234567');
  await page.locator('#createAccount').click();
  assert.match(await page.locator('#registerMessage').textContent(), /كلمة المرور يجب ألا تقل عن 8 أحرف/, 'Short password must show a password-specific validation message');
  assert.equal(await page.evaluate(() => window.__signupCalls), 0, 'Short password must not call Supabase Auth');
  await page.locator('#registerPassword').fill('12345678');
  await page.locator('#createAccount').click();
  await page.waitForFunction(() => window.__signupCalls === 1);
  assert.equal(await page.evaluate(() => window.__signupEmail), 'driver@example.com', 'Hidden RTL format characters must be stripped before signup');
  assert.match(await page.locator('#registerMessage').textContent(), /تأكيد البريد الإلكتروني/, 'Successful signup response without a session must explain email confirmation');
  await page.locator('#registerEmail').fill('offline@example.com');
  await page.locator('#registerPassword').fill('12345678');
  await page.locator('#createAccount').click();
  assert.match(await page.locator('#registerMessage').textContent(), /لم نتمكن من إكمال التسجيل/, 'Thrown network failures must be caught and explained without claiming signup succeeded');
  assert.equal(await page.locator('#createAccount').isDisabled(), false, 'Signup button must recover after a failed request');
  await page.locator('#registerEmail').fill('duplicate@example.com');
  await page.locator('#createAccount').click();
  assert.match(await page.locator('#registerMessage').textContent(), /هذا البريد مرتبط بحساب موجود/, 'Duplicate account path must direct the user to sign in instead of creating another account');

  await page.goto(base + '/marsoul-admin.html', { waitUntil: 'domcontentloaded' });
  await page.locator('#login').waitFor();
  assert.equal(await page.locator('#auth').isVisible(), true, 'Marsoul admin must start at login');
  assert.equal(await page.locator('#panel').isVisible(), false, 'Admin controls must not be visible before login');
  assert.equal(await page.locator('#courierDocumentReview').isVisible(), false, 'Private document review must remain hidden before login');
  assert.ok(await page.locator('#email').count(), 'Admin email field must exist');
  assert.ok(await page.locator('#password').count(), 'Admin password field must exist');
  await page.screenshot({ path: 'artifacts/marsoul-admin-login.png', fullPage: true });
  assert.deepEqual(errors, [], 'Browser pages must not throw JavaScript runtime errors');
  console.log('Marsoul Chromium browser smoke passed: courier login/signup gates and admin pre-login privacy.');
} finally {
  await browser.close();
}
