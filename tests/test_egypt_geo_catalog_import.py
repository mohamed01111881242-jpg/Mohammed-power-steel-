from pathlib import Path
import os
import sys
import unittest

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

from scripts.import_egypt_geo_catalog import import_seed, require_local_dsn, validate_seed

try:
    import psycopg
except ImportError:
    psycopg = None

DSN = os.environ.get("DATABASE_URL", "")

def fixture():
    polygon = {"type": "Polygon", "coordinates": [[[31.2, 30.0], [31.4, 30.0], [31.4, 30.2], [31.2, 30.2], [31.2, 30.0]]]}
    places = [
        {"country_iso3":"EGY","admin_level":"ADM1","parent_source_id":None,"source_provider":"geoBoundaries","source_collection":"gbOpen","source_id":"test-adm1","source_name":"Cairo","display_name":"القاهرة","display_name_ar":"القاهرة","normalized_name":"القاهرة","source_year":"2017","source_snapshot":"test-adm1-snapshot","source_license":"ODbL 1.0","source_url":"https://example.test/adm1","active":False},
        {"country_iso3":"EGY","admin_level":"ADM2","parent_source_id":"test-adm1","source_provider":"geoBoundaries","source_collection":"gbOpen","source_id":"test-adm2","source_name":"Nasr City","display_name":"مدينة نصر","display_name_ar":"مدينة نصر","normalized_name":"مدينة نصر","source_year":"2020","source_snapshot":"test-adm2-snapshot","source_license":"CC BY 3.0 IGO","source_url":"https://example.test/adm2","active":False},
        {"country_iso3":"EGY","admin_level":"OSM","parent_source_id":"test-adm2","source_provider":"OpenStreetMap","source_collection":"place_points","source_id":"node/123","source_name":"مدينة نصر","display_name":"مدينة نصر","display_name_ar":"مدينة نصر","normalized_name":"مدينة نصر","source_year":None,"source_snapshot":"test-osm-snapshot","source_license":"ODbL 1.0","source_url":"https://www.openstreetmap.org/node/123","location_geojson":{"type":"Point","coordinates":[31.35,30.05]},"active":False}
    ]
    return {"manifest":{"country_iso3":"EGY","production_write":False,"all_places_inactive_until_validated":True,"place_count":3,"boundary_count":2,"built_at_utc":"2026-12-28T00:00:00+00:00"},
            "places":places,
            "boundaries":[{"place_source_id":"test-adm1","geometry":polygon,"quality_status":"unreviewed","source_snapshot":"test-adm1-snapshot"},{"place_source_id":"test-adm2","geometry":polygon,"quality_status":"unreviewed","source_snapshot":"test-adm2-snapshot"}]}

@unittest.skipUnless(DSN and psycopg, "DATABASE_URL and psycopg are required for PostgreSQL integration tests")
class EgyptGeoImporterIntegrationTests(unittest.TestCase):
    def test_import_is_idempotent_and_all_rows_remain_inactive(self):
        seed = fixture()
        with psycopg.connect(DSN) as conn:
            first = import_seed(conn, seed)
            second = import_seed(conn, seed)
            with conn.cursor() as cur:
                cur.execute("SELECT count(*), bool_and(NOT is_active) FROM public.geo_places WHERE country_iso3='EGY' AND source_id IN ('test-adm1','test-adm2','node/123')")
                self.assertEqual(cur.fetchone(), (3, True))
                cur.execute("SELECT count(*), bool_and(quality_status='unreviewed') FROM public.geo_boundaries b JOIN public.geo_places p ON p.id=b.place_id WHERE p.source_id IN ('test-adm1','test-adm2')")
                self.assertEqual(cur.fetchone(), (2, True))
                cur.execute("SELECT count(*) FROM public.geo_places child JOIN public.geo_places parent ON parent.id=child.parent_id WHERE child.source_id='node/123' AND parent.source_id='test-adm2'")
                self.assertEqual(cur.fetchone()[0], 1)
                cur.execute("SELECT count(*) FROM public.geo_import_runs WHERE source_collection='Egypt staged catalog' AND source_snapshot='2026-12-28T00:00:00+00:00'")
                self.assertEqual(cur.fetchone()[0], 2)
        self.assertEqual(first["status"], "staged")
        self.assertEqual(second["status"], "staged")

    def test_bad_parent_rolls_back_whole_import(self):
        seed = fixture()
        with psycopg.connect(DSN) as conn:
            import_seed(conn, seed)
            seed["places"][2]["parent_source_id"] = "test-adm1"
            with conn.cursor() as cur:
                cur.execute("SELECT count(*) FROM public.geo_places WHERE source_id IN ('test-adm1','test-adm2','node/123')")
                before = cur.fetchone()[0]
            with self.assertRaisesRegex(ValueError, "could not be linked"):
                import_seed(conn, seed)
            with conn.cursor() as cur:
                cur.execute("SELECT count(*) FROM public.geo_places WHERE source_id IN ('test-adm1','test-adm2','node/123')")
                self.assertEqual(cur.fetchone()[0], before)

class EgyptGeoImporterSafetyTests(unittest.TestCase):
    def test_remote_database_hosts_are_rejected(self):
        for dsn in ("postgresql://user:pass@project.supabase.co:5432/postgres", "postgresql://localhost.example:5432/db"):
            with self.assertRaisesRegex(ValueError, "loopback"):
                require_local_dsn(dsn)

    def test_seed_must_be_inactive_and_nonproduction(self):
        seed = fixture()
        validate_seed(seed)
        seed["places"][0]["active"] = True
        with self.assertRaisesRegex(ValueError, "Active records"):
            validate_seed(seed)

if __name__ == "__main__":
    unittest.main()
