const { test, expect } = require("@playwright/test");

test.describe("مساعد معارف — واجهة الاتصال", () => {
  test("يطلب تسجيل الدخول ولا يستدعي الخدمة عند غياب الجلسة", async ({ page }) => {
    await page.addInitScript(() => {
      window.__assistantCalls = [];
      window.MAAREF_AI_DB = {
        auth: { getSession: async () => ({ data: { session: null }, error: null }) },
        functions: { invoke: async (...args) => {
          window.__assistantCalls.push(args);
          return { data: { reply: "يجب ألا يظهر هذا الرد" }, error: null };
        } }
      };
    });
    await page.goto("/tests/fixtures/maaref-ai-widget.html");
    await page.getByRole("button", { name: /مساعد معارف/ }).click();
    await page.locator("#maarefAiInput").fill("اختبار بدون تسجيل دخول");
    await page.getByRole("button", { name: "إرسال" }).click();
    await expect(page.locator("#maarefAiMessages")).toContainText("سجّل الدخول أولًا");
    expect(await page.evaluate(() => window.__assistantCalls.length)).toBe(0);
  });

  test("يرسل السؤال ويعرض الرد القادم من عقد الخدمة الوهمي", async ({ page }) => {
    await page.addInitScript(() => {
      window.__assistantCalls = [];
      window.MAAREF_AI_DB = {
        auth: { getSession: async () => ({ data: { session: { access_token: "test-session" } }, error: null }) },
        functions: { invoke: async (name, options) => {
          window.__assistantCalls.push({ name, options });
          return { data: { success: true, reply: "رد اختباري من مساعد معارف" }, error: null };
        } }
      };
    });
    await page.goto("/tests/fixtures/maaref-ai-widget.html");
    await page.getByRole("button", { name: /مساعد معارف/ }).click();
    await page.locator("#maarefAiInput").fill("ما أول خطوة لتحسين التشغيل؟");
    await page.getByRole("button", { name: "إرسال" }).click();
    await expect(page.locator("#maarefAiMessages")).toContainText("رد اختباري من مساعد معارف");
    const calls = await page.evaluate(() => window.__assistantCalls);
    expect(calls).toHaveLength(1);
    expect(calls[0].name).toBe("platform-assistant");
    expect(calls[0].options.body.message).toBe("ما أول خطوة لتحسين التشغيل؟");
  });

  test("يعرض حالة واضحة عندما لا يكون عميل Supabase محمّلًا", async ({ page }) => {
    await page.addInitScript(() => { window.MAAREF_AI_DB = null; });
    await page.goto("/tests/fixtures/maaref-ai-widget.html");
    await page.getByRole("button", { name: /مساعد معارف/ }).click();
    await page.locator("#maarefAiInput").fill("اختبار الاتصال");
    await page.getByRole("button", { name: "إرسال" }).click();
    await expect(page.locator("#maarefAiMessages")).toContainText("خدمة الاتصال غير محمّلة");
  });
});

test.describe("الموظفون الافتراضيون — وضع المعاينة المحلي", () => {
  test("يعرض الفريق ويؤكد أن المحادثة محاكاة محلية وليست ذكاءً حيًا", async ({ page }) => {
    const productionRequests = [];
    page.on("request", request => {
      if (request.url().includes("llkxjglbxxsrhagjfhqx.supabase.co")) productionRequests.push(request.url());
    });
    await page.route("https://cdn.jsdelivr.net/**", route => route.abort());
    await page.goto("/ai-workforce.html");
    await expect(page.locator("#app")).toBeVisible();
    await expect(page.locator(".notice")).toContainText("محفوظة محليًا");
    await expect(page.locator("#teamGrid .employee")).toHaveCount(9);
    await page.locator('#teamGrid [data-employee="ceo"]').click();
    await page.locator("#chatInput").fill("اقترح خطة تشغيل قصيرة");
    await page.locator("#chatForm button").click();
    await expect(page.locator("#chatBox")).toContainText("محاكاة مجانية محلية");
    expect(productionRequests).toHaveLength(0);
  });

  test("يسجل اجتماعًا تجريبيًا محليًا ويحدّث العداد", async ({ page }) => {
    await page.route("https://cdn.jsdelivr.net/**", route => route.abort());
    await page.goto("/ai-workforce.html");
    await page.locator("#newMeeting").click();
    await expect(page.locator("#meetingModal")).toHaveClass(/open/);
    await page.locator("#startMeeting").click();
    await expect(page.locator("#meetingStatus")).toContainText("الاجتماع التجريبي جارٍ");
    await page.locator("#endMeeting").click();
    await expect(page.locator("#meetingCount")).toHaveText("1");
    await expect(page.locator("#meetingList")).toContainText("مكتمل");
  });

  test("ينشئ مهمة محلية ويعرضها في قائمة المهام", async ({ page }) => {
    await page.route("https://cdn.jsdelivr.net/**", route => route.abort());
    await page.goto("/ai-workforce.html");
    await page.locator('[data-view="tasks"]').click();
    await page.locator("#taskTitle").fill("مراجعة اختبار المتصفح");
    await page.locator("#taskForm button").click();
    await expect(page.locator("#taskList")).toContainText("مراجعة اختبار المتصفح");
    expect(await page.evaluate(() => localStorage.getItem("maaref_ai_tasks_local"))).toContain("مراجعة اختبار المتصفح");
  });
});

test.describe("الموظفون الافتراضيون — اختبارات قبول إضافية", () => {
  test.beforeEach(async ({ page }) => {
    await page.route("https://cdn.jsdelivr.net/**", route => route.abort());
    await page.goto("/ai-workforce.html");
    await expect(page.locator("#app")).toBeVisible();
  });

  test("تعمل فلاتر التخصص والبحث معًا دون إظهار موظفين من تصنيف آخر", async ({ page }) => {
    await page.locator('[data-filter="operations"]').click();
    await expect(page.locator("#teamGrid .employee")).toHaveCount(3);
    await page.locator("#staffSearch").fill("التوصيل");
    await expect(page.locator("#teamGrid .employee")).toHaveCount(1);
    await expect(page.locator("#teamGrid")).toContainText("مدير التشغيل والنقل");
  });

  test("يرفض بدء اجتماع تجريبي دون اختيار مشارك", async ({ page }) => {
    await page.locator("#newMeeting").click();
    const participants = page.locator("#meetingPeople input[type=checkbox]");
    for (let i = 0; i < await participants.count(); i++) {
      const participant = participants.nth(i);
      if (await participant.isChecked()) await participant.uncheck();
    }
    await page.locator("#startMeeting").click();
    await expect(page.locator("#meetingStatus")).toContainText("اختر موظفًا واحدًا على الأقل");
    await expect(page.locator("#meetingCount")).toHaveText("0");
  });

  test("يحفظ المهمة المحلية بعد إعادة تحميل الصفحة ويعرض العنوان كنص آمن", async ({ page }) => {
    const title = '<img src=x onerror=alert(1)> مراجعة قائمة الموظفين';
    await page.locator('[data-view="tasks"]').click();
    await page.locator("#taskTitle").fill(title);
    await page.locator("#taskForm button").click();
    await expect(page.locator("#taskList")).toContainText(title);
    await expect(page.locator("#taskList img")).toHaveCount(0);
    await page.reload();
    await page.locator('[data-view="tasks"]').click();
    await expect(page.locator("#taskList")).toContainText(title);
    await expect(page.locator("#taskList img")).toHaveCount(0);
  });

  test("يتيح إعادة فتح المهمة المحلية بعد إنهائها", async ({ page }) => {
    await page.locator('[data-view="tasks"]').click();
    await page.locator("#taskTitle").fill("اختبار دورة حياة المهمة");
    await page.locator("#taskForm button").click();
    const task = page.locator("#taskList .task").filter({ hasText: "اختبار دورة حياة المهمة" });
    await task.getByRole("button", { name: "إنهاء" }).click();
    await expect(task).toContainText("مكتملة");
    await task.getByRole("button", { name: "إعادة فتح" }).click();
    await expect(task).toContainText("جديدة");
  });
});
