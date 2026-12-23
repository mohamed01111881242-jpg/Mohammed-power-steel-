import fs from 'node:fs';
import path from 'node:path';

const requiredFiles = [
  'commercial-sports-founder-activation-preview.html',
  'commercial-sports-founder-review-preview.html',
  'commercial-sports-league-operations-preview.html',
  'commercial-youth-sports-hub-preview.html',
  'commercial-youth-sports-roles-preview.html',
  'commercial-youth-sports-store-preview.html',
  'sports-company-dashboard-preview.html',
  'sports-customer-booking-preview.html',
  'sports-customer-hub-preview.html',
  'sports-league-management-preview.html',
  'sports-team-captain-preview.html',
  'sports-team-open-play-preview.html',
  'sports-scout-admin-preview.html',
  'sports-scout-portal-preview.html',
  'commercial-booking-engine-preview.html',
  'commercial-medical-pharmacy-operations-preview.html',
  'docs/maaref-medical-product-implementation-and-test-spec.md',
  'commercial-salon-operations-preview.html',
  'docs/maaref-salon-implementation-and-test-spec.md',
  'commercial-property-hotel-venue-rental-preview.html',
  'commercial-transport-education-contractors-preview.html',
  'commercial-on-demand-delivery-preview.html',
  'commercial-delivery-batch-preview.html',
  'docs/commercial-on-demand-delivery-spec.md',
  'bus.html',
  'bus-admin.html',
  'bus-routes-admin.html',
  'restaurant.html',
  'restaurant-checkout.html',
  'digital-menu-manager.html',
  'storefront.js',
  'commercial-tenant-control-preview.html',
  'commercial-product-showcase.html',
  'commercial-admin-preview.html',
];

const missing = requiredFiles.filter((file) => !fs.existsSync(path.resolve(file)));
if (missing.length) {
  console.error('Deferred-service preservation failed. Missing files:');
  for (const file of missing) console.error(` - ${file}`);
  process.exit(1);
}

const tenantControl = fs.readFileSync('commercial-tenant-control-preview.html', 'utf8');
const requiredCatalogKeys = [
  'id="booking"', 'id="delivery"', 'id="menu"', 'id="restaurantOps"',
  'id="medicalProduct"', 'id="pharmacyProduct"', 'id="salonProduct"',
  'id="sportsProduct"', 'id="propertyProduct"', 'id="hotelProduct"',
  'id="venueProduct"', 'id="rentalProduct"', 'id="transportProduct"',
  'id="educationProduct"',
];
const missingKeys = requiredCatalogKeys.filter((key) => !tenantControl.includes(key));
if (missingKeys.length) {
  console.error('Deferred-service catalog protection failed. Missing keys:');
  for (const key of missingKeys) console.error(` - ${key}`);
  process.exit(1);
}

console.log(`Deferred-service preservation passed: ${requiredFiles.length} files and ${requiredCatalogKeys.length} catalog keys verified.`);
