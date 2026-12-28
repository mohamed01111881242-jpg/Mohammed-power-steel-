from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]

class MaarefGeoCatalogUiTests(unittest.TestCase):
    def test_autocomplete_uses_egypt_catalog_rpc(self):
        source = (ROOT / "maaref-geo-catalog.js").read_text(encoding="utf-8")
        self.assertIn("geo_search_places", source)
        self.assertIn("p_country_iso3:'EGY'", source)
        self.assertIn("p_limit:15", source)

    def test_existing_city_fields_are_progressively_enhanced(self):
        source = (ROOT / "maaref-geo-catalog.js").read_text(encoding="utf-8")
        for selector in ['input[name="city"]', 'courierApplicantCity', 'requestCity',
                         'deliveryDropoffCity', 'courierApplicantAreas', 'freeCourierAreas',
                         ]:
            self.assertIn(selector, source)
        self.assertIn("كتالوج المواقع في قاعدة البيانات", source)
        self.assertIn("لم يتم تغيير البيانات المدخلة", source)

    def test_selection_exposes_stable_place_id_event_and_clears_stale_id(self):
        source = (ROOT / "maaref-geo-catalog.js").read_text(encoding="utf-8")
        self.assertIn("maaref:geo-place-selected", source)
        self.assertIn("maaref:geo-place-cleared", source)
        self.assertIn("input.dataset.geoPlaceName", source)
        self.assertIn("placeId:input.dataset.geoPlaceId", source)
        self.assertIn("adminLevel:input.dataset.geoAdminLevel", source)
        self.assertIn("delete input.dataset.geoPlaceId", source)

    def test_form_reset_clears_stale_geographic_selection_metadata(self):
        source = (ROOT / "maaref-geo-catalog.js").read_text(encoding="utf-8")
        self.assertIn("document.addEventListener('reset'", source)
        for field in ["geoPlaceId", "geoPlaceName", "geoPlaceIds", "geoPlaceNames",
                      "geoAdminLevel", "geoPlaceChanged"]:
            self.assertIn("delete input.dataset." + field, source)

    def test_accessibility_and_safe_dom_rendering(self):
        source = (ROOT / "maaref-geo-catalog.js").read_text(encoding="utf-8")
        for token in ["aria-autocomplete", "aria-expanded", "setAttribute('role','listbox')",
                      "ArrowDown", "ArrowUp", "Escape", "textContent"]:
            self.assertIn(token, source)
        self.assertNotIn("innerHTML", source)

    def test_provider_courier_profile_saves_multiple_place_ids(self):
        source = (ROOT / "provider.html").read_text(encoding="utf-8")
        self.assertIn("maaref-geo-catalog.js", source)
        self.assertIn("set_company_courier_service_area_places", source)
        self.assertIn("dataset.geoPlaceIds", source)
        self.assertIn("dataset.geoPlaceChanged==='true'", source)

    def test_admin_organization_service_areas_save_canonical_place_ids(self):
        source = (ROOT / "admin.html").read_text(encoding="utf-8")
        self.assertIn("admin_set_organization_service_area_places", source)
        self.assertIn("areasField?.dataset.geoPlaceChanged==='true'", source)
        self.assertIn("p_geo_place_ids:placeIds", source)

    def test_admin_delivery_area_saves_selected_city_place_id(self):
        source = (ROOT / "admin.html").read_text(encoding="utf-8")
        self.assertIn("admin_set_delivery_service_area_geo_place", source)
        self.assertIn("p_area_id:area.id", source)
        self.assertIn("select('id').single()", source)

    def test_admin_company_city_saves_canonical_place_id_only_after_city_change(self):
        source = (ROOT / "admin.html").read_text(encoding="utf-8")
        self.assertIn("admin_set_organization_geo_place", source)
        self.assertIn("cityField?.dataset.geoPlaceChanged==='true'", source)
        self.assertIn("p_geo_place_id:placeId", source)

    def test_multi_area_fields_keep_multiple_canonical_place_ids(self):
        source = (ROOT / "maaref-geo-catalog.js").read_text(encoding="utf-8")
        for field in ["courierApplicantAreas", "freeCourierAreas"]:
            self.assertIn("input.id==='" + field + "'", source)
        self.assertIn("input.dataset.geoPlaceIds=JSON.stringify(ids)", source)
        self.assertIn("input.dataset.geoPlaceNames=JSON.stringify(selectedNames)", source)
        self.assertIn("currentNames.includes(x.name)", source)
        self.assertIn("placeIds:JSON.parse(input.dataset.geoPlaceIds||'[]')", source)
        courier = (ROOT / "courier.html").read_text(encoding="utf-8")
        self.assertIn("set_my_delivery_company_application_service_area_places", courier)
        self.assertIn("set_my_platform_courier_service_area_places", courier)
        self.assertIn("dataset.geoPlaceChanged==='true'", courier)

    def test_customer_food_and_delivery_handoffs_attach_selected_dropoff_place(self):
        source = (ROOT / "customer.html").read_text(encoding="utf-8")
        self.assertIn("set_my_delivery_dropoff_geo_place", source)
        self.assertIn("p_request_id:created.id,p_geo_place_id:dropoffGeoId", source)
        self.assertIn("dropoffGeoName===dropoffCityField.value.trim()", source)

    def test_customer_request_attaches_selected_place_through_secure_rpc(self):
        source = (ROOT / "customer.html").read_text(encoding="utf-8")
        self.assertIn("set_my_service_request_geo_place", source)
        self.assertIn("p_request_id:created.id", source)
        self.assertIn("p_geo_place_id:selectedGeoPlaceId", source)
        self.assertIn("legacy city text remains valid", source)

    def test_bus_coordinate_search_is_not_replaced_by_text_autocomplete(self):
        source = (ROOT / "maaref-geo-catalog.js").read_text(encoding="utf-8")
        for selector in ['input[id="areaSearch"]', 'input[id="pickupLabel"]', 'input[id="dropoffLabel"]']:
            self.assertNotIn(selector, source)
        bus = (ROOT / "bus.html").read_text(encoding="utf-8")
        for field in ["areaSearch", "pickupLabel", "dropoffLabel"]:
            self.assertIn('id="' + field + '"', bus)
        self.assertIn("searchCustomerArea", bus)

    def test_bus_admin_fare_area_uses_approved_catalog_with_legacy_fallback(self):
        source = (ROOT / "bus-admin.html").read_text(encoding="utf-8")
        self.assertIn("geo_list_active_admin_places", source)
        self.assertIn("await loadGeoFareAreas()", source)
        self.assertIn("if(error||!Array.isArray(data)||!data.length)return", source)
        self.assertIn("const legacy=Array.from(select.options)", source)
        self.assertIn("option.dataset.geoPlaceName===item.value", source)
        self.assertIn("option.dataset.geoPlaceId=id", source)
        self.assertIn("option.dataset.geoPlaceName===r.service_area", source)
        self.assertIn("if(!areaOption){areaOption=new Option(r.service_area,r.service_area)", source)
        self.assertIn("p_service_area:areaName", source)
        self.assertIn("p_geo_city_place_id:selectedGeoId", source)
        self.assertIn("currentRule?.geo_city_place_id||null", source)
        self.assertIn("option?.dataset.geoLegacy===\'true\'&&window.busGeoFareAreasLoaded?null:(currentRule?.geo_city_place_id||null)", source)
        self.assertNotIn("bus_admin_set_fare_rule_geo_place", source)

    def test_bus_driver_operating_area_uses_canonical_catalog_with_legacy_fallback(self):
        source = (ROOT / "bus.html").read_text(encoding="utf-8")
        self.assertIn("async function loadGeoServiceAreas()", source)
        self.assertIn("await loadGeoServiceAreas()", source)
        self.assertIn("p_geo_city_place_id:", source)
        self.assertIn("option?.dataset.geoPlaceId", source)
        self.assertIn("driverProfile?.geo_city_place_id||null", source)
        self.assertIn("geo_city_place_id", source)

    def test_bus_customer_page_loads_shared_catalog(self):
        source = (ROOT / "bus.html").read_text(encoding="utf-8")
        self.assertIn("maaref-geo-catalog.js", source)
        for field in ["areaSearch", "pickupLabel", "dropoffLabel"]:
            self.assertIn('id="' + field + '"', source)

    def test_core_pages_load_shared_catalog(self):
        for page in ["customer.html", "courier.html", "admin.html", "restaurant.html", "bus-admin.html"]:
            source = (ROOT / page).read_text(encoding="utf-8")
            self.assertIn("maaref-geo-catalog.js", source)

    def test_no_paid_or_external_geocoder_dependency(self):
        source = (ROOT / "maaref-geo-catalog.js").read_text(encoding="utf-8")
        self.assertNotIn("googleapis.com", source)
        self.assertNotIn("mapbox.com", source)
        self.assertNotIn("geoapify.com", source)

if __name__ == "__main__":
    unittest.main()
