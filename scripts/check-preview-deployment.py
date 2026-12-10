from pathlib import Path
import re

workflow = Path(".github/workflows/deploy-pages.yml").read_text(encoding="utf-8")
checks = {
    "uses the existing default-branch dispatchable workflow": bool(re.search(r"(?m)^on:\\s*\\n\\s+workflow_dispatch:", workflow)),
    "feature deployment requires manual branch selection": "github.event_name == 'workflow_dispatch' && github.ref_name == 'feature/maaref-ai-workforce-free'" in workflow,
    "automatic deployments remain limited to main and integration": "branches: [main, integration/maaref-release]" in workflow,
    "public root is rebuilt from main": "ref: main" in workflow and "site-source/ _site/" in workflow,
    "existing integration preview is retained": "ref: integration/maaref-release" in workflow and "preview-source/ _site/preview/" in workflow,
    "feature source is checked out only for manual preview": "path: development-source" in workflow and "development-source/ _site/dev-preview/" in workflow,
    "all write methods are blocked": "!safeMethods.has(method)" in workflow and "navigator.sendBeacon = () => false" in workflow,
    "non-GET forms and XHR writes are blocked": "event.stopImmediatePropagation()" in workflow and "XMLHttpRequest.prototype.send" in workflow,
    "preview auth storage is namespaced": "__maaref_dev_preview__:" in workflow and "key => /^sb-/" in workflow,
    "preview pages are noindex": "noindex,nofollow,noarchive" in workflow,
    "preview verification runs before deployment": workflow.index("Verify development preview is read-only") < workflow.index("Deploy to GitHub Pages"),
    "Pages deployment does not cancel an active deployment": "concurrency:\\n  group: pages" in workflow and "cancel-in-progress: false" in workflow,
}
for name, ok in checks.items():
    print(("PASS" if ok else "FAIL") + " — " + name)
if not all(checks.values()):
    raise SystemExit("Development preview workflow contract failed.")
print(f"Development preview workflow contract passed: {len(checks)} checks.")
