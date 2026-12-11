from pathlib import Path
import re

analytics = Path("maaref-analytics.js").read_text(encoding="utf-8")
config = Path("maaref-analytics-config.js").read_text(encoding="utf-8")
deploy = Path(".github/workflows/deploy-pages.yml").read_text(encoding="utf-8")

pages = {
    "index.html": [],
    "app.html": [],
    "customer.html": ["maaref_signup_succeeded", "maaref_login_succeeded", "maaref_logout"],
    "provider.html": ["maaref_signup_succeeded", "maaref_login_succeeded", "maaref_logout"],
    "courier.html": ["maaref_signup_succeeded", "maaref_login_succeeded", "maaref_logout"],
    "admin.html": ["maaref_login_succeeded"],
}

checks = {
    "analytics disables DOM autocapture": "autocapture: false" in analytics,
    "analytics disables automatic pageviews and pageleaves": "capture_pageview: false" in analytics and "capture_pageleave: false" in analytics,
    "session replay is disabled": "disable_session_recording: true" in analytics,
    "surveys and optional product surfaces are disabled": all(x in analytics for x in ["disable_surveys: true", "disable_conversations: true", "disable_product_tours: true", "disable_web_experiments: true"]),
    "campaign and referrer data are not stored": "save_campaign_params: false" in analytics and "save_referrer: false" in analytics,
    "only internal UUIDs are used for identification": "user.id" in analytics and "posthog.identify(id" in analytics,
    "custom events are allowlisted": "maaref_login_succeeded: true" in analytics and "maaref_signup_succeeded: true" in analytics and "maaref_logout: true" in analytics,
    "no email, phone, or password fields are sent by the analytics client": not re.search(r"email|phone|password|authorization", analytics, re.I),
    "source config contains no live project token": "token: ''" in config and "phc_" not in config,
    "Pages obtains the token only from a GitHub Actions secret": "POSTHOG_PROJECT_TOKEN: ${{ secrets.POSTHOG_PROJECT_TOKEN }}" in deploy,
    "runtime config is generated outside the repository source": "maaref-analytics-config.js" in deploy and "write_text(source" in deploy,
    "development and integration data are separately labeled": all(x in deploy for x in ["development_preview", "integration_preview", "production"]),
}

for page, events in pages.items():
    source = Path(page).read_text(encoding="utf-8")
    checks[f"{page} loads shared analytics config and client"] = "maaref-analytics-config.js" in source and "maaref-analytics.js" in source
    for event in events:
        checks[f"{page} tracks {event}"] = event in source

for label, passed in checks.items():
    print(("PASS" if passed else "FAIL") + " — " + label)

if not all(checks.values()):
    raise SystemExit("PostHog analytics privacy contract failed.")
print(f"PostHog analytics privacy contract passed: {len(checks)} checks.")
