#!/usr/bin/env python3
"""Import an inactive Egypt catalog seed into a disposable local PostgreSQL database only. Never targets production."""
from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
from urllib.parse import urlparse


def require_local_dsn(dsn: str) -> None:
    parsed = urlparse(dsn)
    host = parsed.hostname
    if parsed.scheme not in ("postgres", "postgresql") or host not in ("localhost", "127.0.0.1", "::1"):
        raise ValueError("Safety stop: importer accepts loopback PostgreSQL hosts only; remote/production hosts are blocked.")


def validate_seed(seed: dict) -> None:
    manifest = seed.get("manifest") or {}
    if manifest.get("country_iso3") != "EGY" or manifest.get("production_write") is not False:
        raise ValueError("Seed is not explicitly marked as a non-production Egypt staging seed.")
    if manifest.get("all_places_inactive_until_validated") is not True:
        raise ValueError("Seed must declare all places inactive until validated.")
    places = seed.get("places")
    boundaries = seed.get("boundaries")
    if not isinstance(places, list) or not isinstance(boundaries, list):
        raise ValueError("Seed places and boundaries must be arrays.")
    keys, source_ids = set(), {p.get("source_id") for p in places}
    if None in source_ids:
        raise ValueError("Every place must have a stable source ID.")
    for place in places:
        if place.get("active") is not False:
            raise ValueError("Active records are forbidden in staging import.")
        if place.get("country_iso3") != "EGY":
            raise ValueError("Only Egypt records are accepted.")
        key = (place.get("source_provider"), place.get("source_collection"),
               place.get("country_iso3"), place.get("admin_level"), place.get("source_id"))
        if None in key or key in keys:
            raise ValueError("Missing or duplicate natural source key.")
        keys.add(key)
        level = place.get("admin_level")
        if level == "ADM1" and place.get("parent_source_id") is not None:
            raise ValueError("ADM1 must not have a parent.")
        if level in ("ADM2", "OSM") and place.get("parent_source_id") not in source_ids:
            raise ValueError(f"{level} parent source ID is missing.")
        if level == "OSM":
            point = place.get("location_geojson") or {}
            coords = point.get("coordinates") or []
            if point.get("type") != "Point" or len(coords) != 2:
                raise ValueError("OSM locality must have a valid Point geometry.")
        elif level not in ("ADM1", "ADM2"):
            raise ValueError(f"Unsupported seed admin level: {level}")
    for boundary in boundaries:
        if boundary.get("place_source_id") not in source_ids:
            raise ValueError("Boundary references an unknown place source ID.")
        geometry = boundary.get("geometry") or {}
        if geometry.get("type") not in ("Polygon", "MultiPolygon"):
            raise ValueError("Boundary geometry must be Polygon or MultiPolygon.")
    if manifest.get("place_count") != len(places) or manifest.get("boundary_count") != len(boundaries):
        raise ValueError("Manifest counts do not match seed payload.")


def geometry_hash(geometry: dict) -> str:
    raw = json.dumps(geometry, ensure_ascii=False, sort_keys=True, separators=(",", ":")).encode("utf-8")
    return hashlib.sha256(raw).hexdigest()


def import_seed(conn, seed: dict) -> dict:
    validate_seed(seed)
    from psycopg.types.json import Jsonb

    places = seed["places"]
    boundaries = seed["boundaries"]
    manifest = seed["manifest"]
    with conn.transaction():
        with conn.cursor() as cur:
            cur.execute("CREATE TEMP TABLE stage_geo_places(payload jsonb) ON COMMIT DROP")
            cur.execute("CREATE TEMP TABLE stage_geo_boundaries(payload jsonb) ON COMMIT DROP")
            with cur.copy("COPY stage_geo_places(payload) FROM STDIN") as copy:
                for item in places:
                    copy.write_row((Jsonb(item),))
            with cur.copy("COPY stage_geo_boundaries(payload) FROM STDIN") as copy:
                for item in boundaries:
                    copy.write_row((Jsonb(item),))

            cur.execute("""
                INSERT INTO public.geo_places(
                  parent_id,country_iso3,admin_level,source_name,display_name_ar,display_name,
                  normalized_name,source_provider,source_collection,source_id,source_year,
                  source_snapshot,source_license,source_url,is_active
                )
                SELECT NULL,p->>'country_iso3',p->>'admin_level',p->>'source_name',
                  nullif(p->>'display_name_ar',''),p->>'display_name',p->>'normalized_name',
                  p->>'source_provider',p->>'source_collection',p->>'source_id',
                  nullif(p->>'source_year',''),nullif(p->>'source_snapshot',''),
                  p->>'source_license',p->>'source_url',false
                FROM (SELECT payload p FROM stage_geo_places) s
                WHERE p->>'admin_level'='ADM1'
                ON CONFLICT(source_provider,source_collection,country_iso3,admin_level,source_id)
                DO UPDATE SET source_name=excluded.source_name,
                  display_name_ar=excluded.display_name_ar,display_name=excluded.display_name,
                  normalized_name=excluded.normalized_name,source_year=excluded.source_year,
                  source_snapshot=excluded.source_snapshot,source_license=excluded.source_license,
                  source_url=excluded.source_url,is_active=false,updated_at=now()
            """)

            # Insert ADM2 before OSM: OSM rows depend on the ADM2 UUIDs created here.
            # Insert ADM2 administrative units after ADM1 parents exist.
            cur.execute("""
                INSERT INTO public.geo_places(
                  parent_id,country_iso3,admin_level,source_name,display_name_ar,display_name,
                  normalized_name,source_provider,source_collection,source_id,source_year,
                  source_snapshot,source_license,source_url,is_active
                )
                SELECT parent.id,p->>'country_iso3',p->>'admin_level',p->>'source_name',
                  nullif(p->>'display_name_ar',''),p->>'display_name',p->>'normalized_name',
                  p->>'source_provider',p->>'source_collection',p->>'source_id',
                  nullif(p->>'source_year',''),nullif(p->>'source_snapshot',''),
                  p->>'source_license',p->>'source_url',false
                FROM stage_geo_places s
                CROSS JOIN LATERAL (SELECT s.payload AS p) item
                JOIN public.geo_places parent
                  ON parent.country_iso3=p->>'country_iso3'
                 AND parent.admin_level='ADM1'
                 AND parent.source_provider='geoBoundaries'
                 AND parent.source_collection='gbOpen'
                 AND parent.source_id=p->>'parent_source_id'
                WHERE p->>'admin_level'='ADM2'
                ON CONFLICT(source_provider,source_collection,country_iso3,admin_level,source_id)
                DO UPDATE SET parent_id=excluded.parent_id,source_name=excluded.source_name,
                  display_name_ar=excluded.display_name_ar,display_name=excluded.display_name,
                  normalized_name=excluded.normalized_name,source_year=excluded.source_year,
                  source_snapshot=excluded.source_snapshot,source_license=excluded.source_license,
                  source_url=excluded.source_url,is_active=false,updated_at=now()
            """)

            # OSM locality points are children of the matched ADM2, never ADM1.
            cur.execute("""
                INSERT INTO public.geo_places(
                  parent_id,country_iso3,admin_level,source_name,display_name_ar,display_name,
                  normalized_name,location_geojson,source_provider,source_collection,source_id,
                  source_year,source_snapshot,source_license,source_url,is_active
                )
                SELECT parent.id,p->>'country_iso3',p->>'admin_level',p->>'source_name',
                  nullif(p->>'display_name_ar',''),p->>'display_name',p->>'normalized_name',
                  p->'location_geojson',p->>'source_provider',p->>'source_collection',p->>'source_id',
                  nullif(p->>'source_year',''),nullif(p->>'source_snapshot',''),
                  p->>'source_license',p->>'source_url',false
                FROM stage_geo_places s
                CROSS JOIN LATERAL (SELECT s.payload AS p) item
                JOIN public.geo_places parent
                  ON parent.country_iso3=p->>'country_iso3'
                 AND parent.admin_level='ADM2'
                 AND parent.source_provider='geoBoundaries'
                 AND parent.source_collection='gbOpen'
                 AND parent.source_id=p->>'parent_source_id'
                WHERE p->>'admin_level'='OSM'
                ON CONFLICT(source_provider,source_collection,country_iso3,admin_level,source_id)
                DO UPDATE SET parent_id=excluded.parent_id,source_name=excluded.source_name,
                  display_name_ar=excluded.display_name_ar,display_name=excluded.display_name,
                  normalized_name=excluded.normalized_name,location_geojson=excluded.location_geojson,
                  source_year=excluded.source_year,source_snapshot=excluded.source_snapshot,
                  source_license=excluded.source_license,source_url=excluded.source_url,
                  is_active=false,updated_at=now()
            """)

            cur.execute("""
                SELECT count(*) FROM stage_geo_places s
                WHERE s.payload->>'admin_level' IN ('ADM2','OSM')
                  AND NOT EXISTS (
                    SELECT 1 FROM public.geo_places p
                    WHERE p.country_iso3=s.payload->>'country_iso3'
                      AND p.admin_level=s.payload->>'admin_level'
                      AND p.source_provider=s.payload->>'source_provider'
                      AND p.source_collection=s.payload->>'source_collection'
                      AND p.source_id=s.payload->>'source_id'
                      AND EXISTS (
                        SELECT 1 FROM public.geo_places parent
                        WHERE parent.id=p.parent_id
                          AND parent.source_id=s.payload->>'parent_source_id'
                          AND parent.admin_level=CASE s.payload->>'admin_level'
                            WHEN 'ADM2' THEN 'ADM1' ELSE 'ADM2' END
                      )
                  )
            """)
            unresolved = cur.fetchone()[0]
            if unresolved:
                raise ValueError(f"{unresolved} child places could not be linked to a parent; transaction rolled back.")

            for boundary in boundaries:
                boundary["geometry_sha256"] = geometry_hash(boundary["geometry"])
            cur.execute("CREATE TEMP TABLE stage_geo_boundary_rows(payload jsonb) ON COMMIT DROP")
            with cur.copy("COPY stage_geo_boundary_rows(payload) FROM STDIN") as copy:
                for item in boundaries:
                    copy.write_row((Jsonb(item),))
            cur.execute("""
                INSERT INTO public.geo_boundaries(place_id,geometry_geojson,geometry_sha256,quality_status,source_snapshot)
                SELECT p.id,s.payload->'geometry',s.payload->>'geometry_sha256','unreviewed',
                       s.payload->>'source_snapshot'
                FROM stage_geo_boundary_rows s
                JOIN public.geo_places p
                  ON p.country_iso3='EGY' AND p.admin_level IN ('ADM1','ADM2')
                 AND p.source_provider='geoBoundaries' AND p.source_collection='gbOpen'
                 AND p.source_id=s.payload->>'place_source_id'
                ON CONFLICT(place_id,source_snapshot) DO NOTHING
            """)

            cur.execute("""
                INSERT INTO public.geo_place_aliases(
                  place_id,alias,normalized_alias,language_code,source_provider,source_id
                )
                SELECT p.id,s.payload->>'source_name',
                  private.normalize_geo_name(s.payload->>'source_name'),'en',
                  s.payload->>'source_provider',s.payload->>'source_id'
                FROM stage_geo_places s
                JOIN public.geo_places p
                  ON p.country_iso3=s.payload->>'country_iso3'
                 AND p.admin_level=s.payload->>'admin_level'
                 AND p.source_provider=s.payload->>'source_provider'
                 AND p.source_collection=s.payload->>'source_collection'
                 AND p.source_id=s.payload->>'source_id'
                WHERE coalesce(s.payload->>'display_name_ar','')<>''
                  AND private.normalize_geo_name(s.payload->>'source_name')<>p.normalized_name
                ON CONFLICT(place_id,normalized_alias,source_provider) DO NOTHING
            """)

            cur.execute("""
                INSERT INTO public.geo_import_runs(
                  country_iso3,source_provider,source_collection,source_snapshot,status,
                  feature_counts,manifest,completed_at
                ) VALUES ('EGY','mixed','Egypt staged catalog',%s,'staged',%s,%s,now())
                RETURNING id
            """, (manifest.get("built_at_utc") or "unknown",
                  Jsonb({"places": len(places), "boundaries": len(boundaries)}), Jsonb(manifest)))
            run_id = str(cur.fetchone()[0])
            cur.execute("SELECT count(*) FROM public.geo_places WHERE country_iso3='EGY' AND NOT is_active")
            staged_count = cur.fetchone()[0]
            cur.execute("SELECT count(*) FROM public.geo_boundaries WHERE quality_status='unreviewed'")
            unreviewed_count = cur.fetchone()[0]
    return {"import_run_id": run_id, "inactive_egypt_places": staged_count,
            "unreviewed_boundaries": unreviewed_count, "status": "staged"}


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--seed", required=True)
    parser.add_argument("--dsn", default=os.environ.get("DATABASE_URL", ""))
    args = parser.parse_args()
    if not args.dsn:
        parser.error("Provide --dsn or DATABASE_URL.")
    require_local_dsn(args.dsn)
    seed = json.loads(Path(args.seed).read_text(encoding="utf-8"))
    import psycopg
    with psycopg.connect(args.dsn) as conn:
        result = import_seed(conn, seed)
    print(json.dumps(result, ensure_ascii=False))
    print("Loopback-only staging import completed. No production database can be targeted.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
