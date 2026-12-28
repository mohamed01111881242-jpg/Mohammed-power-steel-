import importlib.util
import pathlib
import unittest

MODULE_PATH = pathlib.Path(__file__).parents[1] / "scripts" / "import_egypt_boundaries.py"
spec = importlib.util.spec_from_file_location("import_egypt_boundaries", MODULE_PATH)
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


class BoundaryValidationTests(unittest.TestCase):
    def feature(self, source_id="EGY-1", name="Test governorate"):
        return {
            "type": "Feature",
            "properties": {"shapeID": source_id, "shapeName": name},
            "geometry": {"type": "Polygon", "coordinates": [[[31.0, 30.0], [31.1, 30.0], [31.1, 30.1], [31.0, 30.0]]]},
        }

    def test_rejects_wrong_country(self):
        with self.assertRaisesRegex(ValueError, "country/level mismatch"):
            module.validate_level("ADM1", {"boundaryISO": "USA", "boundaryType": "ADM1"}, {"type": "FeatureCollection", "features": []})

    def test_rejects_empty_or_incomplete_geometry(self):
        feature = self.feature()
        feature["geometry"] = None
        with self.assertRaisesRegex(ValueError, "missing/unsupported geometry"):
            module.validate_level("ADM1", {"boundaryISO": "EGY", "boundaryType": "ADM1"}, {"type": "FeatureCollection", "features": [feature] * 20})

    def test_rejects_duplicate_ids(self):
        features = [self.feature("same") for _ in range(20)]
        with self.assertRaisesRegex(ValueError, "duplicate source ID"):
            module.validate_level("ADM1", {"boundaryISO": "EGY", "boundaryType": "ADM1"}, {"type": "FeatureCollection", "features": features})

    def test_accepts_minimum_adm1_fixture(self):
        features = [self.feature(f"EGY-{i}") for i in range(20)]
        result = module.validate_level("ADM1", {"boundaryISO": "EGY", "boundaryType": "ADM1"}, {"type": "FeatureCollection", "features": features})
        self.assertEqual(len(result["features"]), 20)
        self.assertEqual(result["features"][0]["maaref"]["source_id"], "EGY-0")


if __name__ == "__main__":
    unittest.main()
