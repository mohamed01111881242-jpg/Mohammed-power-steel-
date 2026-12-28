#!/usr/bin/env python3
"""Build a source-attributed, non-production Egypt geographic catalog seed."""
from __future__ import annotations

import argparse
import datetime as dt
import hashlib
import json
import pathlib
import re
import sys


def normalize_name(value: str) -> str:
    value = value.translate(str.maketrans({"أ":"ا","إ":"ا","آ":"ا","ٱ":"ا","ى":"ي","ـ":""}))
    return re.sub(r"\s+", " ", value.strip().lower())


def read_json(path: pathlib.Path):
    return json.loads(path.read_text(encoding="utf-8"))


def build_seed(boundaries_dir: pathlib.Path, osm_dir: pathlib.Path, joined_path: pathlib.Path):
    boundary_manifest = read_json(boundaries_dir / "manifest.json")
    adm1 = read_json(boundaries_dir / "egypt-adm1.geojson")["features"]
    adm2 = read_json(boundaries_dir / "egypt-adm2.geojson")["features"]
    osm_manifest = read_json(osm_dir / "manifest.json")
    joined = read_json(joined_path)
    places, boundary_rows = [], []
    known_ids = set()

    def add_admin(feature, level):
        props = feature.get("properties") or {}
        source_id = props.get("shapeID")
        source_name = props.get("shapeName")
        if not source_id or not source_name:
            raise ValueError(f"{level} feature missing shapeID or shapeName")
        if source_id in known_ids:
            raise ValueError(f"duplicate administrative source ID: {source_id}")
        known_ids.add(source_id)
        parent_source_id = props.get("ADM1_ID") if level == "ADM2" else None
        if parent_source_id and parent_source_id not in {p["source_id"] for p in places}:
            raise ValueError(f"ADM2 parent missing from ADM1 catalog: {parent_source_id}")
        name_ar = next((props.get(k) for k in ("name_ar","NAME_AR","shapeNameArabic","arabic_name","الاسم") if isinstance(props.get(k),str) and props.get(k).strip()), None)
        place = {
            "country_iso3": "EGY",
            "admin_level": level,
            "parent_source_id": parent_source_id,
            "source_provider": "geoBoundaries",
            "source_collection": "gbOpen",
            "source_id": str(source_id),
            "source_name": source_name,
            "display_name": name_ar or source_name,
            "display_name_ar": name_ar,
            "normalized_name": normalize_name(name_ar or source_name),
            "source_year": boundary_manifest["levels"][level].get("boundary_year"),
            "source_snapshot": boundary_manifest["levels"][level].get("boundary_id"),
            "source_license": boundary_manifest["levels"][level].get("license"),
            "source_url": boundary_manifest["levels"][level].get("source_url"),
            "active": False,
        }
        places.append(place)
        boundary_rows.append({
            "place_source_id": str(source_id),
            "geometry": feature.get("geometry"),
            "quality_status": "unreviewed",
            "source_snapshot": place["source_snapshot"],
        })

    for feature in adm1:
        add_admin(feature, "ADM1")
    for feature in adm2:
        add_admin(feature, "ADM2")

    for item in joined.get("places", []):
        parent_source_id = item.get("parent_source_id")
        if parent_source_id not in known_ids:
            raise ValueError(f"OSM locality has unknown parent ADM2: {parent_source_id}")
        source_id = item.get("source_id")
        if not source_id or source_id in known_ids:
            raise ValueError(f"missing or duplicate OSM source ID: {source_id}")
        known_ids.add(source_id)
        places.append({
            "country_iso3": "EGY",
            "admin_level": "OSM",
            "parent_source_id": parent_source_id,
            "source_provider": "OpenStreetMap",
            "source_collection": "place_points",
            "source_id": source_id,
            "source_name": item.get("source_name") or item["display_name_ar"],
            "display_name": item["display_name"],
            "display_name_ar": item["display_name_ar"],
            "normalized_name": normalize_name(item["display_name_ar"]),
            "source_year": None,
            "source_snapshot": osm_manifest.get("retrieved_at_utc"),
            "source_license": "ODbL 1.0",
            "source_url": item.get("source_url"),
            "location_geojson": item.get("location_geojson"),
            "active": False,
        })

    manifest = {
        "country_iso3": "EGY",
        "built_at_utc": dt.datetime.now(dt.timezone.utc).isoformat(),
        "place_count": len(places),
        "boundary_count": len(boundary_rows),
        "adm1_count": len(adm1),
        "adm2_count": len(adm2),
        "osm_arabic_locality_count": len(joined.get("places", [])),
        "osm_unresolved_count": len(joined.get("unresolved", [])),
        "all_places_inactive_until_validated": True,
        "production_write": False,
        "sources": {
            "administrative_boundaries": boundary_manifest["levels"],
            "osm": {
                "license": osm_manifest.get("license"),
                "attribution": osm_manifest.get("attribution"),
                "query_endpoint": osm_manifest.get("query_endpoint"),
                "retrieved_at_utc": osm_manifest.get("retrieved_at_utc"),
            },
        },
    }
    return {"manifest": manifest, "places": places, "boundaries": boundary_rows, "unresolved_osm": joined.get("unresolved", [])}


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--boundaries", required=True)
    parser.add_argument("--osm", required=True)
    parser.add_argument("--joined", required=True)
    parser.add_argument("--output", required=True)
    args = parser.parse_args()
    try:
        seed = build_seed(pathlib.Path(args.boundaries), pathlib.Path(args.osm), pathlib.Path(args.joined))
        output = pathlib.Path(args.output)
        output.parent.mkdir(parents=True, exist_ok=True)
        payload = json.dumps(seed, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
        output.write_bytes(payload)
        print(f"Catalog seed: {seed['manifest']['place_count']} places, {seed['manifest']['boundary_count']} boundaries; sha256={hashlib.sha256(payload).hexdigest()}")
        print("All records are inactive staging data. No database or production writes were performed.")
        return 0
    except Exception as exc:
        print(f"Catalog seed build failed: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
