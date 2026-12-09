#!/usr/bin/env python3
"""Guard the native Android and PWA entry points against mobile/web drift."""
from pathlib import Path
import json

root = Path(__file__).resolve().parents[1]
app = (root / "app.html").read_text(encoding="utf-8")
manifest = json.loads((root / "maaref.webmanifest").read_text(encoding="utf-8"))
capacitor = json.loads((root / "capacitor.config.json").read_text(encoding="utf-8"))
android_workflow = (root / ".github/workflows/build-android-apk.yml").read_text(encoding="utf-8")
courier_workflow = (root / ".github/workflows/build-courier-apk.yml").read_text(encoding="utf-8")
worker = (root / "sw.js").read_text(encoding="utf-8")
courier = (root / "courier.html").read_text(encoding="utf-8")

checks = {
    "Unified app home has a mobile viewport": 'name="viewport"' in app and "width=device-width" in app,
    "Unified app home respects device safe areas": "env(safe-area-inset-top)" in app and "env(safe-area-inset-bottom)" in app,
    "Unified app home has native-style bottom navigation": 'class="bottom"' in app and 'aria-label="التنقل الرئيسي"' in app,
    "Unified app home avoids nested iframe navigation": "<iframe" not in app.lower(),
    "Unified app home exposes a direct restaurant ordering route": 'href="./customer.html#restaurantCatalog"' in app,
    "Unified app home exposes merchant restaurant and delivery tools": 'href="./business-tools.html"' in app,
    "Unified app home offers a browser-native install prompt": 'id="installAppButton"' in app and "beforeinstallprompt" in app and 'id="installAppHint"' in app,
    "iOS install guidance is available without a browser prompt": "إضافة إلى الشاشة الرئيسية" in app,
    "Courier workspace styles contain real CSS line breaks": "\\n" not in courier,
    "Customer, bus, provider, courier, city and support routes exist": all(
        f'href="./{route}"' in app for route in [
            "customer.html", "bus.html", "provider.html", "business-tools.html", "courier.html", "obour.html"
        ]
    ) and 'customer.html#customerInsights' in app,
    "PWA opens the unified app home": manifest.get("start_url") == "./app.html",
    "Capacitor package identity is stable": capacitor.get("appId") == "com.maaref.platform",
    "Capacitor web bundle directory is www": capacitor.get("webDir") == "www",
    "Main Android build uses app.html as native entry": "cp app.html www/index.html" in android_workflow,
    "Main Android build includes all root HTML, JS, manifests and icons": "cp ./*.html ./*.js ./*.webmanifest www/" in android_workflow and "cp -R icons www/icons" in android_workflow,
    "Courier Android build includes all runtime HTML, JS, manifests and icons": "cp ./*.html ./*.js ./*.webmanifest courier-app/www/" in courier_workflow and "cp -R icons courier-app/www/icons" in courier_workflow,
    "Offline worker only caches static asset destinations": 'const staticDestination = ["script", "style", "image", "font"].includes(request.destination);' in worker and 'if (!staticDestination) return;' in worker,
}
failed = [name for name, passed in checks.items() if not passed]
for name, passed in checks.items():
    print(f'{"OK" if passed else "FAIL"}: {name}')
if failed:
    raise SystemExit(f"{len(failed)} mobile app contract(s) failed")
print(f"Mobile app contracts OK: {len(checks)} checks.")
