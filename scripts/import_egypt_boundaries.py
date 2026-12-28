#!/usr/bin/env python3
"""Fetch and validate Egypt administrative boundaries without writing to production.

The default output is a local staging directory. This script deliberately has no
Supabase credentials, database client, or deployment side effects.
"""
from __future__ import annotations

import argparse
import datetime as dt
import hashlib
import json
import pathlib
import sys
import urllib.request

API = "https://www.geoboundaries.org/api/current/gbOpen/EGY/{level}/"
LEVELS = ("ADM1", "ADM2")
MIN_FEATURES = {"ADM1": 20, "ADM2": 300}
USER_AGENT = "Maaref-City-Catalog/1.0 (open-data boundary validation)"


def fetch_json(url: str):
    request = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(request, timeout=90) as response:
        return json.loads(response.read().decode("utf-8"))


def feature_name(properties: dict) -> str:
    for key in ("shapeName", "name", "NAME_2", "NAME_1", "admin", "name_en", "name_ar"):
        value = properties.get(key)
        if isinstance(value, str) and value.strip():
            return value.strip()
    raise ValueError("feature has no usable source name")


def validate_level(level: str, metadata: dict, collection: dict) -> dict:
    if metadata.get("boundaryISO") != "EGY" or metadata.get("boundaryType") != level:
        raise ValueError(f"{level}: metadata country/level mismatch")
    if collection.get("type") != "FeatureCollection":
        raise ValueError(f"{level}: download is not a GeoJSON FeatureCollection")
    features = collection.get("features")
    if not isinstance(features, list) or len(features) < MIN_FEATURES[level]:
        raise ValueError(f"{level}: suspicious feature count: {len(features) if isinstance(features, list) else 'invalid'}")
    seen = set()
    valid = []
    for index, feature in enumerate(features):
        if not isinstance(feature, dict) or feature.get("type") != "Feature":
            raise ValueError(f"{level}: feature {index} has invalid type")
        geometry = feature.get("geometry")
        if not isinstance(geometry, dict) or geometry.get("type") not in ("Polygon", "MultiPolygon"):
            raise ValueError(f"{level}: feature {index} has missing/unsupported geometry")
        coordinates = geometry.get("coordinates")
        if not isinstance(coordinates, list) or not coordinates:
            raise ValueError(f"{level}: feature {index} has empty coordinates")
        properties = feature.get("properties") or {}
        name = feature_name(properties)
        stable_id = properties.get("shapeID") or properties.get("shapeISO")
        if not stable_id:
            raise ValueError(f"{level}: feature {index} has no stable source ID")
        if stable_id in seen:
            raise ValueError(f"{level}: duplicate source ID {stable_id}")
        seen.add(stable_id)
        valid.append({
            "type": "Feature",
            "id": str(stable_id),
            "properties": properties,
            "geometry": geometry,
            "maaref": {
                "source": "geoBoundaries gbOpen",
                "country_iso3": "EGY",
                "admin_level": level,
                "source_id": str(stable_id),
                "source_name": name,
                "source_name_ar": next((properties.get(key) for key in ("name_ar", "NAME_AR", "shapeNameArabic", "arabic_name", "الاسم") if isinstance(properties.get(key), str) and properties.get(key).strip()), None),
                "parent_id": properties.get("ADM1_ID") if level == "ADM2" else None,
                "parent_name": properties.get("ADM1_NAME") if level == "ADM2" else None,
            },
        })
    return {
        "type": "FeatureCollection",
        "name": f"Egypt {level}",
        "features": valid,
    }


def run(output: pathlib.Path) -> dict:
    output.mkdir(parents=True, exist_ok=True)
    manifest = {
        "country": "Egypt",
        "country_iso3": "EGY",
        "provider": "geoBoundaries",
        "collection": "gbOpen",
        "retrieved_at_utc": dt.datetime.now(dt.timezone.utc).isoformat(),
        "production_write": False,
        "levels": {},
    }
    for level in LEVELS:
        metadata = fetch_json(API.format(level=level))
        download_url = metadata.get("gjDownloadURL") or metadata.get("simplifiedGeometryGeoJSON")
        if not download_url:
            raise ValueError(f"{level}: API did not provide a GeoJSON URL")
        collection = fetch_json(download_url)
        normalized = validate_level(level, metadata, collection)
        payload = json.dumps(normalized, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
        filename = f"egypt-{level.lower()}.geojson"
        (output / filename).write_bytes(payload)
        manifest["levels"][level] = {
            "file": filename,
            "feature_count": len(normalized["features"]),
            "arabic_name_feature_count": sum(1 for feature in normalized["features"] if feature["maaref"]["source_name_ar"]),
            "sha256": hashlib.sha256(payload).hexdigest(),
            "boundary_id": metadata.get("boundaryID"),
            "boundary_year": metadata.get("boundaryYear"),
            "boundary_year_represented": metadata.get("boundaryYearRepresented"),
            "source_data_update_date": metadata.get("sourceDataUpdateDate"),
            "build_date": metadata.get("buildDate"),
            "source": metadata.get("boundarySource"),
            "source_url": metadata.get("boundarySourceURL"),
            "license": metadata.get("boundaryLicense"),
            "license_source": metadata.get("licenseSource"),
            "download_url": download_url,
        }
    (output / "manifest.json").write_text(
        json.dumps(manifest, ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
    )
    return manifest


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--output", default="build/egypt-boundaries")
    args = parser.parse_args()
    try:
        manifest = run(pathlib.Path(args.output))
    except Exception as exc:  # fail closed; no partial catalog promotion
        print(f"Boundary import validation failed: {exc}", file=sys.stderr)
        return 1
    for level, item in manifest["levels"].items():
        print(f"{level}: {item['feature_count']} features; Arabic source names={item['arabic_name_feature_count']}; sha256={item['sha256']}")
    print("Validated staging export only. No database or production writes were performed.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
