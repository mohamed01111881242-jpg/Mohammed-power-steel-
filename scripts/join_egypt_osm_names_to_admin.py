#!/usr/bin/env python3
"""Attach OSM Arabic locality points to the containing Egypt ADM2 unit."""
from __future__ import annotations

import argparse
import datetime as dt
import hashlib
import json
import pathlib
import sys

from shapely.geometry import Point, shape
from shapely.strtree import STRtree


def load_collection(path: pathlib.Path):
    payload = json.loads(path.read_text(encoding="utf-8"))
    if payload.get("type") != "FeatureCollection":
        raise ValueError(f"{path} is not a GeoJSON FeatureCollection")
    return payload.get("features") or []


def join_places(boundaries_path: pathlib.Path, osm_path: pathlib.Path):
    admin_features = load_collection(boundaries_path)
    osm_features = load_collection(osm_path)
    polygons, admin_ids, admin_names = [], [], []
    for feature in admin_features:
        props = feature.get("properties") or {}
        source_id = props.get("shapeID")
        geometry = feature.get("geometry")
        if not source_id or not geometry:
            continue
        polygon = shape(geometry)
        if polygon.is_empty or not polygon.is_valid:
            continue
        polygons.append(polygon)
        admin_ids.append(str(source_id))
        admin_names.append(props.get("shapeName"))

    if not polygons:
        raise ValueError("No valid ADM2 polygons were available")
    tree = STRtree(polygons)
    joined, unresolved = [], []
    seen = set()
    for feature in osm_features:
        props = feature.get("properties") or {}
        osm_id = feature.get("id") or f"{props.get('osm_type')}/{props.get('osm_id')}"
        if not osm_id or osm_id in seen:
            continue
        geometry = feature.get("geometry") or {}
        coords = geometry.get("coordinates") or []
        if geometry.get("type") != "Point" or len(coords) < 2:
            continue
        point = Point(float(coords[0]), float(coords[1]))
        if not (-180 <= point.x <= 180 and -90 <= point.y <= 90):
            continue
        candidates = tree.query(point)
        containing = [int(i) for i in candidates if polygons[int(i)].covers(point)]
        if not containing:
            unresolved.append({"osm_id": osm_id, "name_ar": props.get("name_ar"), "coordinates": [point.x, point.y]})
            continue
        # If source polygons overlap, attach to the smallest containing admin unit.
        chosen = min(containing, key=lambda i: polygons[i].area)
        name_ar = props.get("name_ar")
        if not isinstance(name_ar, str) or not name_ar.strip():
            continue
        seen.add(osm_id)
        joined.append({
            "source_provider": "OpenStreetMap",
            "source_collection": "place_points",
            "source_id": str(osm_id),
            "admin_level": "OSM",
            "parent_source_provider": "geoBoundaries",
            "parent_source_collection": "gbOpen",
            "parent_admin_level": "ADM2",
            "parent_source_id": admin_ids[chosen],
            "parent_source_name": admin_names[chosen],
            "source_name": props.get("name") or name_ar,
            "display_name": name_ar,
            "display_name_ar": name_ar,
            "normalized_name": name_ar,
            "place_type": props.get("place"),
            "name_en": props.get("name_en"),
            "wikidata": props.get("wikidata"),
            "population": props.get("population"),
            "location_geojson": {"type": "Point", "coordinates": [point.x, point.y]},
            "source_url": props.get("source_url"),
            "source_license": "ODbL 1.0",
        })
    return joined, unresolved


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--boundaries", required=True)
    parser.add_argument("--osm", required=True)
    parser.add_argument("--output", required=True)
    args = parser.parse_args()
    try:
        joined, unresolved = join_places(pathlib.Path(args.boundaries), pathlib.Path(args.osm))
        output = pathlib.Path(args.output)
        output.parent.mkdir(parents=True, exist_ok=True)
        payload = {
            "country_iso3": "EGY",
            "source": "OpenStreetMap",
            "license": "ODbL 1.0",
            "retrieved_at_utc": dt.datetime.now(dt.timezone.utc).isoformat(),
            "joined_place_count": len(joined),
            "unresolved_place_count": len(unresolved),
            "places": joined,
            "unresolved": unresolved,
        }
        output.write_text(json.dumps(payload, ensure_ascii=False, separators=(",", ":")) + "\n", encoding="utf-8")
        digest = hashlib.sha256(output.read_bytes()).hexdigest()
        print(f"Arabic localities attached to ADM2: {len(joined)}; unresolved: {len(unresolved)}; sha256={digest}")
        print("Output is a staging dataset only; no database or production writes were performed.")
        return 0
    except Exception as exc:
        print(f"OSM/ADM2 spatial join failed: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
