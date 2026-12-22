# Digital Menu — 30-Day Commercial Launch Plan

Status: partial feature-branch implementation exists; the digital-menu product is NOT end-to-end tested or ready for sale.
Branch: feature/maaref-commercial-platform
Production: main must remain unchanged.

## Commercial objective

Validate willingness to pay before expanding development. Target: interview 10 restaurant owners, secure 3 pilot commitments, and convert at least 1 pilot into a paid customer within 30 days of a working MVP being available. These are targets, not guaranteed outcomes.

## First customer segment

Start with independent restaurants, cafes, takeaways, and small local chains in Greater Cairo/Obour. Prioritize owners who:
- currently share menu photos/PDFs or repeatedly answer price questions on WhatsApp;
- change prices or availability often;
- have one to three branches;
- can make a purchase decision directly.

Do not initially target large chains with complex POS integrations.

## MVP offer — sell only what is working

Required before accepting payment:
1. Mobile-friendly public menu link.
2. Restaurant name, logo, and basic colors.
3. Categories and items with photos, descriptions, and prices.
4. Owner login and dashboard to add/edit/hide items and publish changes.
5. QR code that opens the published menu.
6. Correct tenant isolation and public-read restrictions.
7. Tested backup, error handling, and a simple support/contact route.

Defer from the first release unless already implemented and tested: native ordering, payment processing, POS integration, custom domains, advanced analytics, complex promotions, and automated WhatsApp messaging. A WhatsApp button may open a prefilled customer message only if that behavior is implemented and tested; do not describe it as automated WhatsApp integration.

## Pricing experiments — hypotheses, not approved final prices

Test simple, transparent offers with real owners:
- Starter: EGP 249/month or EGP 2,490/year — one branch, standard branding, QR, menu editing.
- Plus: EGP 399/month or EGP 3,990/year — richer item options/promotions and additional menu capacity, only if implemented.
- Multi-branch: quote after confirming branch count and actual supported capability.
- Setup/onboarding: optional one-time fee only if there is real work such as menu data entry, photo preparation, or staff training.

Offer a limited pilot to the first few restaurants in exchange for structured feedback. Any discount must have a clear end date. Do not promise lifetime free use. Validate price sensitivity through paid commitments, not compliments.

## Sales process

1. Build a prospect list of 30 nearby restaurants using public business contact channels.
2. Contact 10 owners and ask how they currently share menus and update prices.
3. Show a working demo using sample data; never use another restaurant's private data.
4. Offer a short guided pilot with a clear scope and expiry date.
5. Ask for payment only when the promised features are live and tested.
6. Record objections, requested features, decision-maker, next action, and outcome in a simple lead tracker.
7. Review the funnel weekly and change one variable at a time (segment, offer, price, or message).

## First outreach message

"أهلاً، إحنا بنجهز منيو إلكتروني للمطاعم يفتح من لينك أو QR على ترابيزة العميل، وتقدر تعدل الأصناف والأسعار بنفسك بدل إرسال صور المنيو كل مرة. بنختار عدد محدود من المطاعم لتجربة النسخة الأولى. ينفع أعرف حضرتك بتحدّث المنيو عندك إزاي حاليًا، وهل تحب تشوف نموذج عملي؟"

This is an invitation to a demo, not a claim that the product is already live.

## Qualification questions for a sales conversation

- How many branches do you have?
- How often do prices/items change?
- How do customers currently see the menu?
- Who will update the menu?
- Would a QR menu solve a real problem for you?
- What would make you pay monthly for it?
- Which feature is essential on day one?

## Metrics and decision gates

Track weekly:
- prospects contacted;
- owner conversations completed;
- demos shown;
- pilot commitments;
- paid customers and collected revenue;
- conversion from demo to paid;
- setup time per restaurant;
- support time per customer;
- monthly hosting/support cost per active restaurant;
- churn/cancellation reasons.

Continue investing if owners repeatedly identify the same problem and at least some pay for the working MVP. Re-scope if owners like the idea but will not pay, if setup is too manual, or if support costs exceed the price.

## Brand and credibility checklist

Before public promotion:
- choose and verify the final company/product name and domain availability;
- create a simple landing page with real screenshots from the working product;
- show clear package limits, contact details, terms, and support expectations;
- publish only capabilities that have passed testing;
- prepare a short demo video and a one-page PDF offer;
- collect customer permission before displaying their logo, menu, or testimonial.

## Build sequence on the feature branch

1. Inspect current repository structure and existing auth/routing before choosing implementation files.
2. Build the smallest isolated menu MVP without changing current Maaref operational flows.
3. Add a dedicated commercial/menu data boundary and server-side tenant authorization before real customer data.
4. Add automated tests for cross-tenant access, draft-vs-published visibility, branch scoping, and license status.
5. Deploy only to a separate preview/staging target after review; no merge or production deployment without explicit owner approval.
6. Run a pilot with test data, then onboard paying restaurants only after security and operational checks pass.

## Explicit exclusions for the first paid MVP

- No online payments.
- No claim of automatic WhatsApp messaging.
- No POS integration.
- No promise of custom domains or advanced analytics.
- No reseller self-provisioning until owner controls, quotas, licensing, and audit logs are implemented.
- No change to the current Maaref production application or database.

## Current truth

This document is a commercial launch plan. It does not mean the digital menu, billing, reseller portal, or tenant-isolation backend has been implemented. The existing architecture document remains the approved design baseline; implementation requires separate code, database migrations, security tests, and review.
