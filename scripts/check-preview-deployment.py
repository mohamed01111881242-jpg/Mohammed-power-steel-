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
    "preview is read-only": "MAAREF_READ_ONLY_PREVIEW" in workflow and "supabase\\\\.co" in workflow,
    "preview auth storage is namespaced": "__maaref_dev_preview__:" in workflow and "key => /^sb-/" in workflow,
    "preview pages are noindex": "noindex,nofollow,noarchive" in workflow,
    "Pages deployment remains explicit": "actions/deploy-pages@v4" in workflow and "concurrency:\\n  group: pages" in workflow,
}
for name, ok in checks.items():
    print(("PASS" if ok else "FAIL") + " — " + name)
if not all(checks.values()):
    raise SystemExit("Development preview workflow contract failed.")
print(f"Development preview workflow contract passed: {len(checks)} checks.")
