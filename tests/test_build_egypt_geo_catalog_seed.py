import importlib.util
import json
import pathlib
import tempfile
import unittest

MODULE_PATH = pathlib.Path(__file__).parents[1] / "scripts" / "build_egypt_geo_catalog_seed.py"
spec = importlib.util.spec_from_file_location("build_egypt_geo_catalog_seed", MODULE_PATH)
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


class GeoCatalogSeedTests(unittest.TestCase):
    def test_arabic_name_normalization(self):
        self.assertEqual(module.normalize_name("  أإآٱىـ  القاهرة  "), "ااااي القاهرة")

    def test_builds_inactive_source_attributed_hierarchy(self):
        with tempfile.TemporaryDirectory() as directory:
            root = pathlib.Path(directory)
            bd, od = root / "boundaries", root / "osm"
            bd.mkdir(); od.mkdir()
            (bd / "manifest.json").write_text(json.dumps({
                "levels": {
                    "ADM1": {"boundary_year": "2017", "boundary_id": "EGY-ADM1-v1", "license": "ODbL 1.0", "source_url": "https://example.test/adm1"},
                    "ADM2": {"boundary_year": "2020", "boundary_id": "EGY-ADM2-v1", "license": "CC BY 3.0 IGO", "source_url": "https://example.test/adm2"}
                }
            }), encoding="utf-8")
            adm1 = {"type":"FeatureCollection","features":[{"type":"Feature","properties":{"shapeID":"gov-1","shapeName":"Cairo Governorate"},"geometry":{"type":"Polygon","coordinates":[[[31,30],[32,30],[32,31],[31,31],[31,30]]]}}]}
            adm2 = {"type":"FeatureCollection","features":[{"type":"Feature","properties":{"shapeID":"markaz-1","shapeName":"Test Markaz","ADM1_ID":"gov-1"},"geometry":{"type":"Polygon","coordinates":[[[31,30],[32,30],[32,31],[31,31],[31,30]]]}}]}
            (bd / "egypt-adm1.geojson").write_text(json.dumps(adm1), encoding="utf-8")
            (bd / "egypt-adm2.geojson").write_text(json.dumps(adm2), encoding="utf-8")
            (od / "manifest.json").write_text(json.dumps({"license":"ODbL 1.0","attribution":"© OpenStreetMap contributors","query_endpoint":"https://overpass.test","retrieved_at_utc":"2026-12-28T00:00:00Z"}), encoding="utf-8")
            joined = {"places":[{"source_id":"node/123","parent_source_id":"markaz-1","source_name":"Test City","display_name":"مدينة اختبار","display_name_ar":"مدينة اختبار","location_geojson":{"type":"Point","coordinates":[31.5,30.5]},"source_url":"https://www.openstreetmap.org/node/123"}],"unresolved":[]}
            joined_path = root / "joined.json"
            joined_path.write_text(json.dumps(joined), encoding="utf-8")
            seed = module.build_seed(bd, od, joined_path)
            self.assertEqual(seed["manifest"]["place_count"], 3)
            self.assertEqual(seed["manifest"]["boundary_count"], 2)
            self.assertEqual(seed["places"][1]["parent_source_id"], "gov-1")
            locality = seed["places"][2]
            self.assertEqual(locality["parent_source_id"], "markaz-1")
            self.assertFalse(locality["active"])
            self.assertEqual(locality["display_name_ar"], "مدينة اختبار")

    def test_rejects_locality_with_unknown_parent(self):
        with tempfile.TemporaryDirectory() as directory:
            root = pathlib.Path(directory)
            bd, od = root / "boundaries", root / "osm"
            bd.mkdir(); od.mkdir()
            (bd / "manifest.json").write_text(json.dumps({"levels":{"ADM1":{},"ADM2":{}}}), encoding="utf-8")
            for level in ("adm1","adm2"):
                (bd / f"egypt-{level}.geojson").write_text(json.dumps({"type":"FeatureCollection","features":[]}), encoding="utf-8")
            (od / "manifest.json").write_text(json.dumps({}), encoding="utf-8")
            joined_path = root / "joined.json"
            joined_path.write_text(json.dumps({"places":[{"source_id":"node/1","parent_source_id":"missing","display_name_ar":"مكان"}]}), encoding="utf-8")
            seed = module.build_seed(bd, od, joined_path)
            self.assertEqual(seed["places"], [])
            self.assertEqual(len(seed["unresolved_osm"]), 1)
            self.assertEqual(seed["unresolved_osm"][0]["reason"], "parent_adm2_not_linked_to_adm1")


if __name__ == "__main__":
    unittest.main()
