import importlib.util
import pathlib
import unittest

MODULE_PATH = pathlib.Path(__file__).parents[1] / "scripts" / "import_egypt_osm_arabic_place_names.py"
spec = importlib.util.spec_from_file_location("import_egypt_osm_arabic_place_names", MODULE_PATH)
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


class OSMArabicNameTests(unittest.TestCase):
    def test_detects_arabic_script(self):
        self.assertTrue(module.contains_arabic("القاهرة"))
        self.assertFalse(module.contains_arabic("Cairo"))

    def test_prefers_name_ar_and_keeps_stable_osm_id(self):
        feature = module.element_feature({
            "type": "node", "id": 123, "lat": 30.0, "lon": 31.0,
            "tags": {"place": "city", "name": "Cairo", "name:ar": "القاهرة"}
        })
        self.assertEqual(feature["id"], "node/123")
        self.assertEqual(feature["properties"]["name_ar"], "القاهرة")

    def test_uses_arabic_name_when_name_ar_missing(self):
        feature = module.element_feature({
            "type": "node", "id": 124, "lat": 30.0, "lon": 31.0,
            "tags": {"place": "town", "name": "مدينة تجريبية"}
        })
        self.assertEqual(feature["properties"]["name_ar"], "مدينة تجريبية")

    def test_skips_non_arabic_and_invalid_locations(self):
        self.assertIsNone(module.element_feature({
            "type": "node", "id": 125, "lat": 30.0, "lon": 31.0,
            "tags": {"place": "city", "name": "Cairo"}
        }))
        self.assertIsNone(module.element_feature({
            "type": "way", "id": 126, "center": {"lat": 99.0, "lon": 31.0},
            "tags": {"place": "village", "name:ar": "قرية"}
        }))


if __name__ == "__main__":
    unittest.main()
