import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import vm from "node:vm";

const html = readFileSync("restaurant-checkout.html", "utf8");
const start = html.indexOf("async function verifyCartAgainstPublishedMenu(){");
const end = html.indexOf("\nfunction renderCart(){", start);
assert.ok(start >= 0 && end > start, "Published-menu validation function must remain extractable.");
const source = html.slice(start, end);

const restaurantId = "11111111-1111-4111-8111-111111111111";
const itemId = "22222222-2222-4222-8222-222222222222";
const published = {
  brand_name: "معارف",
  restaurants: [{
    organization_id: restaurantId,
    menu: [{
      id: itemId,
      name: "وجبة اختبار",
      price_egp: 100,
      is_available: true,
      price_options: [{ name: "كبير", price: 130 }],
      addons: [{ name: "جبنة", price: 15 }, { name: "صوص", price: 5 }]
    }]
  }]
};
const validCart = () => ({
  restaurantId,
  publicSlug: "test-menu",
  publicHost: "",
  items: [{
    itemId, name: "وجبة اختبار", variantName: "كبير",
    quantity: 2, price: 130,
    addons: [{ name: "جبنة", price: 15 }],
    extrasTotal: 15, lineTotal: 290
  }]
});
async function validate(cart) {
  const context = {
    cartState: cart,
    location: { hostname: "example.test" },
    db: { rpc: async (name, args) => {
      assert.equal(name, "commercial_public_tenant_storefront");
      assert.equal(JSON.stringify(args), JSON.stringify({ p_slug: "test-menu", p_host: null }));
      return { data: published, error: null };
    } }
  };
  vm.runInNewContext(source + "\nthis.validate = verifyCartAgainstPublishedMenu;", context);
  return context.validate();
}
async function rejects(cart, pattern) {
  await assert.rejects(() => validate(cart), pattern);
}

const accepted = await validate(validCart());
assert.equal(accepted.restaurant.organization_id, restaurantId);
assert.equal(accepted.brand, "معارف");
console.log("PASS current published variant/add-on prices are accepted.");

const stalePrice = validCart();
stalePrice.items[0].price = 129;
await rejects(stalePrice, /تغير سعر/);
console.log("PASS stale unit price is rejected.");

const staleLineTotal = validCart();
staleLineTotal.items[0].lineTotal = 270;
await rejects(staleLineTotal, /تغير سعر/);
console.log("PASS altered line total is rejected.");

const unknownItem = validCart();
unknownItem.items[0].itemId = "33333333-3333-4333-8333-333333333333";
await rejects(unknownItem, /لم يعد متاحًا/);
console.log("PASS item outside the published menu is rejected.");
const unavailableItem = validCart();
published.restaurants[0].menu[0].is_available = false;
await rejects(unavailableItem, /لم يعد متاحًا/);
published.restaurants[0].menu[0].is_available = true;
console.log("PASS unavailable menu item is rejected.");
const alteredName = validCart();
alteredName.items[0].name = "اسم صنف مزيف";
await rejects(alteredName, /اسم الصنف تغير/);
console.log("PASS client item-name snapshot mismatch is rejected.");


const tooManyLines = validCart();
tooManyLines.items = Array.from({ length: 51 }, () => ({ ...validCart().items[0] }));
await rejects(tooManyLines, /50 صنفًا/);
console.log("PASS cart line count above the database-safe limit is rejected.");

const tooManyAddons = validCart();
tooManyAddons.items[0].addons = Array.from({ length: 21 }, (_, i) => ({ name: "إضافة " + i, price: 0 }));
await rejects(tooManyAddons, /20/);
console.log("PASS add-on count above the database-safe limit is rejected.");


const invalidQuantity = validCart();
invalidQuantity.items[0].quantity = 51;
await rejects(invalidQuantity, /كمية غير صالحة/);
console.log("PASS quantity outside database bounds is rejected.");

const unknownAddon = validCart();
unknownAddon.items[0].addons = [{ name: "إضافة غير موجودة", price: 15 }];
await rejects(unknownAddon, /لم تعد متاحة/);
console.log("PASS add-on outside the published catalog is rejected.");

const duplicateAddon = validCart();
duplicateAddon.items[0].addons = [
  { name: "جبنة", price: 15 }, { name: "جبنة", price: 15 }
];
await rejects(duplicateAddon, /تكرار إضافة/);
console.log("PASS duplicate add-on selection is rejected.");

const alteredExtras = validCart();
alteredExtras.items[0].extrasTotal = 0;
await rejects(alteredExtras, /تغير سعر/);
console.log("PASS altered extras subtotal is rejected.");

console.log("PASS published-menu checkout cart validation runtime matrix.");
