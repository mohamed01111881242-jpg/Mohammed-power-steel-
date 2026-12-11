from pathlib import Path

workflow = Path(".github/workflows/deploy-pages.yml").read_text(encoding="utf-8")
checks = {
    "workflow remains manually dispatchable": "on:\n  workflow_dispatch:" in workflow,
    "development preview is restricted to the dedicated branch": "github.ref_name == 'feature/maaref-ai-workforce-free'" in workflow,
    "development branch pushes trigger preview updates": "push:\n    branches:\n      - feature/maaref-ai-workforce-free" in workflow,
    "release automation remains limited to main and integration": "branches: [main, integration/maaref-release]" in workflow,
    "public root is rebuilt from main": "ref: main" in workflow and "site-source/ _site/" in workflow,
    "existing integration preview is retained": "ref: integration/maaref-release" in workflow and "preview-source/ _site/preview/" in workflow,
    "feature source is copied only into the isolated development preview": "path: development-source" in workflow and "development-source/ _site/dev-preview/" in workflow,
    "all HTTP methods to Supabase are blocked, including GET": "const isSupabaseRequest = url" in workflow and "if (isSupabaseRequest(url) || !safeMethods.has(method))" in workflow,
    "XHR requests to Supabase are blocked": "__maarefPreviewHost" in workflow and r"supabase\.co" in workflow,
    "Supabase realtime WebSockets are blocked": "new Proxy(NativeWebSocket" in workflow and "قاعدة البيانات معطّلة في المعاينة" in workflow,
    "non-GET forms and sendBeacon are blocked": "event.stopImmediatePropagation()" in workflow and "navigator.sendBeacon = () => false" in workflow,
    "preview auth storage is namespaced": "__maaref_dev_preview__:" in workflow and "key => /^sb-/" in workflow,
    "preview pages are noindex": "noindex,nofollow,noarchive" in workflow,
    "preview CSP allows only same-origin and PostHog telemetry connections": "Content-Security-Policy" in workflow and "connect-src 'self' https://*.posthog.com" in workflow,
    "preview verification runs before deployment": workflow.index("Verify development preview is read-only") < workflow.index("Deploy to GitHub Pages"),
    "Pages deployment does not cancel an active deployment": "concurrency:\n  group: pages" in workflow and "cancel-in-progress: false" in workflow,
}
for name, ok in checks.items():
    print(("PASS" if ok else "FAIL") + " — " + name)
if not all(checks.values()):
    raise SystemExit("Development preview workflow contract failed.")
print(f"Development preview workflow contract passed: {len(checks)} checks.")
