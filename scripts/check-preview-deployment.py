from pathlib import Path
import re

workflow = Path(".github/workflows/preview-development.yml").read_text(encoding="utf-8")
checks = {
    "manual dispatch only": bool(re.search(r"(?m)^on:\s*\n\s+workflow_dispatch:", workflow)) and not re.search(r"(?m)^\s+(push|pull_request|workflow_run):", workflow),
    "explicit confirmation defaults false": "publish_preview:" in workflow and "required: true" in workflow and "default: false" in workflow,
    "development branch is enforced": "github.ref_name == 'feature/maaref-ai-workforce-free'" in workflow,
    "main is used for the public root": "ref: main" in workflow and "main-source/ _site/" in workflow,
    "integration preview is retained": "ref: integration/maaref-release" in workflow and "integration-source/ _site/preview/" in workflow,
    "feature branch is isolated under dev-preview": "ref: ${{ github.ref }}" in workflow and "development-source/ _site/dev-preview/" in workflow,
    "preview is read-only": "MAAREF_READ_ONLY_PREVIEW" in workflow and "supabase\\.co" in workflow,
    "auth storage is namespaced": "__maaref_dev_preview__:" in workflow,
    "preview is not indexed": "noindex,nofollow,noarchive" in workflow,
    "Pages deploy is explicit": "actions/deploy-pages@v4" in workflow and "if: inputs.publish_preview == true" in workflow,
}
for name, ok in checks.items():
    print(("PASS" if ok else "FAIL") + " — " + name)
if not all(checks.values()):
    raise SystemExit("Development preview workflow contract failed.")
print(f"Development preview workflow contract passed: {len(checks)} checks.")
