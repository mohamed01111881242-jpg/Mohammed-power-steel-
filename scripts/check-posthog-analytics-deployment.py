from pathlib import Path

deploy = Path(".github/workflows/deploy-pages.yml").read_text(encoding="utf-8")
preview = Path("scripts/check-preview-deployment.py").read_text(encoding="utf-8")
analytics = Path("maaref-analytics.js").read_text(encoding="utf-8")
config = Path("maaref-analytics-config.js").read_text(encoding="utf-8")

checks = {
    "project token is read from an Actions secret": "POSTHOG_PROJECT_TOKEN: ${{ secrets.POSTHOG_PROJECT_TOKEN }}" in deploy,
    "project token is not written to the repository config": "token: ''" in config and "phc_" not in config,
    "deployment config is generated only in the build artifact": "write_text(source" in deploy,
    "US ingestion host is used": "https://us.i.posthog.com" in deploy and "https://us.i.posthog.com" in config,
    "production, integration, and development are separately labeled": all(x in deploy for x in ["production", "integration_preview", "development_preview"]),
    "preview CSP explicitly allows PostHog telemetry": "connect-src 'self' https://*.posthog.com" in deploy,
    "preview still blocks Supabase API requests": "if (isSupabaseRequest(url) || !safeMethods.has(method))" in deploy,
    "preview still blocks Supabase realtime": "supabase\\.co" in deploy and "new Proxy(NativeWebSocket" in deploy,
    "analytics SDK disables autocapture and replay": "autocapture: false" in analytics and "disable_session_recording: true" in analytics,
    "analytics uses no customer-entered credentials as properties": "posthog.identify(id" in analytics and "email" not in analytics and "password" not in analytics and "phone" not in analytics,
    "preview boundary regression check is updated": "preview CSP allows only same-origin and PostHog telemetry connections" in preview,
}
for name, ok in checks.items():
    print(("PASS" if ok else "FAIL") + " — " + name)
if not all(checks.values()):
    raise SystemExit("PostHog deployment boundary check failed.")
print(f"PostHog deployment boundary check passed: {len(checks)} checks.")
