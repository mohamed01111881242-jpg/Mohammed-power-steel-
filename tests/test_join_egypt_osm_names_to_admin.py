import importlib.util
import json
import pathlib
import tempfile
import unittest

MODULE_PATH = pathlib.Path(__file__).parents[1] / "scripts" / "join_egypt_osm_names_to_admin.py"
spec = importlib.util.spec_from_file_location("join_egypt_osm_names_to_admin", MODULE_PATH)
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


class OSMAdminJoinTests(unittest.TestCase):
    def test_attaches_arabic_place_to_containing_adm2(self):
        with tempfile.TemporaryDirectory() as directory:
            root = pathlib.Path(directory)
            boundaries = {
                "type": "FeatureCollection",
                "features": [{
                    "type": "Feature",
                    "properties": {"shapeID": "EGY-ADM2-1", "shapeName": "Test Markaz"},
                    "geometry": {"type": "Polygon", "coordinates": [[[31,30],[32,30],[32,31],[31,31],[31,30]]]}
                }]
            }
            osm = {
                "type": "FeatureCollection",
                "features": [{
                    "type": "Feature", "id": "node/7",
                    "properties": {"name_ar": "مدينة اختبار", "name": "Test City", "place": "city", "source_url": "https://www.openstreetmap.org/node/7"},
                    "geometry": {"type": "Point", "coordinates": [31.5,30.5]}
                }]
            }
            bp, op = root / "adm2.geojson", root / "osm.geojson"
            bp.write_text(json.dumps(boundaries), encoding="utf-8")
            op.write_text(json.dumps(osm), encoding="utf-8")
            joined, unresolved = module.join_places(bp, op)
            self.assertEqual(len(joined), 1)
            self.assertEqual(joined[0]["parent_source_id"], "EGY-ADM2-1")
            self.assertEqual(joined[0]["display_name_ar"], "مدينة اختبار")
            self.assertEqual(unresolved, [])

    def test_unmatched_point_is_not_assigned_to_a_guessed_district(self):
        with tempfile.TemporaryDirectory() as directory:
            root = pathlib.Path(directory)
            boundaries = {
                "type": "FeatureCollection",
                "features": [{
                    "type": "Feature", "properties": {"shapeID": "EGY-ADM2-1", "shapeName": "Test"},
                    "geometry": {"type": "Polygon", "coordinates": [[[31,30],[32,30],[32,31],[31,31],[31,30]]]}
                }]
            }
            osm = {
                "type": "FeatureCollection",
                "features": [{
                    "type": "Feature", "id": "node/8",
                    "properties": {"name_ar": "مكان خارج الحدود"},
                    "geometry": {"type": "Point", "coordinates": [35,30.5]}
                }]
            }
            bp, op = root / "adm2.geojson", root / "osm.geojson"
            bp.write_text(json.dumps(boundaries), encoding="utf-8")
            op.write_text(json.dumps(osm), encoding="utf-8")
            joined, unresolved = module.join_places(bp, op)
            self.assertEqual(joined, [])
            self.assertEqual(unresolved[0]["osm_id"], "node/8")


if __name__ == "__main__":
    unittest.main()
