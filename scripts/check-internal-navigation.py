#!/usr/bin/env python3
"""Check local href/src targets referenced by root-level Maaref HTML pages."""
from html.parser import HTMLParser
from pathlib import Path
from urllib.parse import unquote, urlsplit

ROOT = Path(__file__).resolve().parents[1]
ATTRS = {"href", "src", "poster", "action"}
IGNORED_SCHEMES = {"http", "https", "mailto", "tel", "javascript", "data", "blob", "sms"}

class LocalReferenceParser(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.references = []

    def handle_starttag(self, tag, attrs):
        for key, value in attrs:
            if key in ATTRS and value:
                self.references.append((tag, key, value.strip()))

broken = []
checked = 0
for page in sorted(ROOT.glob("*.html")):
    parser = LocalReferenceParser()
    parser.feed(page.read_text(encoding="utf-8"))
    for tag, attr, raw in parser.references:
        parsed = urlsplit(raw)
        if parsed.scheme.lower() in IGNORED_SCHEMES or parsed.netloc:
            continue
        target_path = unquote(parsed.path)
        if not target_path:
            continue
        if target_path.startswith("/"):
            target = ROOT / target_path.lstrip("/")
        else:
            target = page.parent / target_path
        target = target.resolve()
        if ROOT not in target.parents and target != ROOT:
            broken.append((page.name, tag, attr, raw, "path escapes repository"))
            continue
        checked += 1
        if not target.exists():
            broken.append((page.name, tag, attr, raw, "local target does not exist"))

for page, tag, attr, raw, reason in broken:
    print(f"FAIL: {page}: <{tag} {attr}={raw!r}> — {reason}")
if broken:
    raise SystemExit(f"{len(broken)} broken local reference(s) across {checked} checked references.")
print(f"Internal navigation OK: {checked} local href/src/poster/action references checked across root HTML pages.")
