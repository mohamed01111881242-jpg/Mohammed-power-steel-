#!/usr/bin/env python3
"""Fetch Arabic OSM place-name labels for Egypt; no database writes."""
from __future__ import annotations

import argparse
import datetime as dt
import json
import pathlib
import sys
import urllib.parse
import urllib.request

ENDPOINTS = (
    "https://overpass-api.de/api/interpreter",
    "https://overpass.kumi.systems/api/interpreter",
)
QUERY = r"""
[out:json][timeout:150];
area["ISO3166-1"="EG"]["admin_level"="2"]->.egypt;
(
  nwr(area.egypt)["place"~"^(city|town|village|hamlet|suburb|neighbourhood)$"]["name"];
);
out center tags;
"""
USER_AGENT = "Maaref-City-Catalog/1.0 (OSM Arabic place-name import)"


def contains_arabic(value: str) -> bool:
    return any(
        ("\u0600" <= char <= "\u06ff")
        or ("\u0750" <= char <= "\u077f")
        or ("\u08a0" <= char <= "\u08ff")
        for char in value
    )


def element_feature(element: dict):
    tags = element.get("tags") or {}
    name = tags.get("name")
    name_ar = tags.get("name:ar")
    arabic = name_ar if isinstance(name_ar, str) and name_ar.strip() else (
        name if isinstance(name, str) and contains_arabic(name) else None
    )
    if not arabic:
        return None
    location = element if element.get("type") == "node" else (element.get("center") or {})
    lat, lon = location.get("lat"), location.get("lon")
    if not isinstance(lat, (int, float)) or not isinstance(lon, (int, float)):
        return None
    if not (-90 <= lat <= 90 and -180 <= lon <= 180):
        return None
    osm_type, osm_id = element.get("type"), element.get("id")
    if osm_type not in ("node", "way", "relation") or not isinstance(osm_id, int):
        return None
    return {
        "type": "Feature",
        "id": f"{osm_type}/{osm_id}",
        "geometry": {"type": "Point", "coordinates": [lon, lat]},
        "properties": {
            "osm_type": osm_type,
            "osm_id": osm_id,
            "place": tags.get("place"),
            "name": name,
            "name_ar": arabic,
            "name_en": tags.get("name:en"),
            "wikidata": tags.get("wikidata"),
            "population": tags.get("population"),
            "source": "OpenStreetMap",
            "source_license": "ODbL 1.0",
            "source_url": f"https://www.openstreetmap.org/{osm_type}/{osm_id}",
        },
    }


def fetch_elements():
    body = urllib.parse.urlencode({"data": QUERY}).encode("utf-8")
    errors = []
    for endpoint in ENDPOINTS:
        request = urllib.request.Request(
            endpoint,
            data=body,
            headers={"User-Agent": USER_AGENT, "Content-Type": "application/x-www-form-urlencoded"},
        )
        try:
            with urllib.request.urlopen(request, timeout=180) as response:
                payload = json.loads(response.read().decode("utf-8"))
            if not isinstance(payload.get("elements"), list):
                raise ValueError("Overpass response has no elements array")
            return payload["elements"], endpoint
        except Exception as exc:
            errors.append(f"{endpoint}: {exc}")
    raise RuntimeError("All Overpass endpoints failed: " + " | ".join(errors))


def run(output: pathlib.Path):
    elements, endpoint = fetch_elements()
    features = []
    seen = set()
    for element in elements:
        feature = element_feature(element)
        if feature and feature["id"] not in seen:
            seen.add(feature["id"])
            features.append(feature)
    output.mkdir(parents=True, exist_ok=True)
    collection = {"type": "FeatureCollection", "name": "Egypt OSM Arabic place names", "features": features}
    (output / "egypt-osm-arabic-place-names.geojson").write_text(
        json.dumps(collection, ensure_ascii=False, separators=(",", ":")) + "\n", encoding="utf-8"
    )
    manifest = {
        "country": "Egypt",
        "country_iso3": "EGY",
        "source": "OpenStreetMap",
        "license": "ODbL 1.0",
        "attribution": "© OpenStreetMap contributors",
        "query_endpoint": endpoint,
        "retrieved_at_utc": dt.datetime.now(dt.timezone.utc).isoformat(),
        "queried_elements": len(elements),
        "arabic_place_features": len(features),
        "database_write": False,
    }
    (output / "manifest.json").write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    return manifest


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--output", default="build/egypt-osm-arabic")
    args = parser.parse_args()
    try:
        manifest = run(pathlib.Path(args.output))
    except Exception as exc:
        print(f"OSM Arabic place-name import failed: {exc}", file=sys.stderr)
        return 1
    print(f"OSM elements={manifest['queried_elements']}; Arabic place names={manifest['arabic_place_features']}")
    print("Staging export only; no database or production writes were performed.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
