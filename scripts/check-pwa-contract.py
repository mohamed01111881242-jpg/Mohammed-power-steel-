#!/usr/bin/env python3
"""Static contract checks for the Maaref PWA shell and manifest."""
import json
import re
from pathlib import Path

root = Path(__file__).resolve().parents[1]
manifest_path = root / "maaref.webmanifest"
worker_path = root / "sw.js"
manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
worker = worker_path.read_text(encoding="utf-8")

shell_match = re.search(r"const SHELL = \[(.*?)\];", worker, re.S)
assert shell_match, "Service worker shell list is missing"
shell_urls = re.findall(r'"([^"]+)"', shell_match.group(1))
assert len(shell_urls) == len(set(shell_urls)), "Service worker shell contains duplicate URLs"
for url in shell_urls:
    if url.startswith("./"):
        local_path = (root / url[2:]).resolve()
        assert root.resolve() in local_path.parents or local_path == root.resolve(), f"Shell URL escapes repository: {url}"
        assert local_path.exists(), f"Service worker shell resource is missing: {url}"

assert manifest.get("name") == "منصة معارف", "PWA manifest name is missing or incorrect"
assert manifest.get("start_url") == "./app.html", "PWA start URL must open the unified mobile-first app home"
assert (root / "app.html").is_file(), "Unified mobile-first app home is missing"
assert manifest.get("scope") == "./", "PWA scope must remain inside the deployed app path"
assert manifest.get("display") == "standalone", "PWA display mode must be standalone"

icons = manifest.get("icons") or []
assert icons, "PWA manifest must declare at least one icon"
for icon in icons:
    src = icon.get("src")
    assert src, "Every PWA icon needs a source path"
    icon_path = (root / src.removeprefix("./")).resolve()
    assert root.resolve() in icon_path.parents, f"Icon escapes repository root: {src}"
    assert icon_path.is_file(), f"Manifest icon file is missing: {src}"
    assert icon.get("type") in {"image/svg+xml", "image/png", "image/webp"}, f"Unsupported icon type: {src}"

for required in [
    '"./customer.html"',
    '"./provider.html"',
    '"./courier.html"',
    '"./bus.html"',
    '"./admin.html"',
    '"./business-tools.html"',
    '"./bus-admin.html"',
    '"./city-admin.html"',
    '"./supervisor.html"',
    '"./supervisor.webmanifest"',
    '"./supervisor-icon.svg"',
    '"./offline.html"',
    '"./icons/maaref-icon.svg"',
    '"./icons/maaref-maskable.svg"',
]:
    assert required in worker, f"Offline shell is missing {required}"

assert 'if (request.method !== "GET") return;' in worker, (
    "Service worker must ignore non-GET requests"
)
assert 'if (url.origin !== self.location.origin) return;' in worker, (
    "Service worker must ignore cross-origin requests"
)
assert 'if (request.mode === "navigate")' in worker, (
    "Service worker must keep network-first navigation handling"
)
assert 'const staticDestination = ["script", "style", "image", "font"].includes(request.destination);' in worker, (
    "Only static script, style, image, and font assets may use the asset cache"
)
assert 'if (!staticDestination) return;' in worker, (
    "Service worker must not cache API or dynamic fetch requests"
)
assert "self.clients.claim()" in worker, "Service worker activation must claim controlled clients"

print(f"PWA contract OK: {len(icons)} manifest icons exist; navigation-only offline shell and fallback are configured.")
