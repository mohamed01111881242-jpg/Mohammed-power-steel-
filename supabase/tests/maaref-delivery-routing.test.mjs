import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import vm from 'node:vm';

const source = readFileSync('maaref-delivery-routing.js', 'utf8');
const requests = [];
const context = {
  window: {},
  AbortController,
  setTimeout,
  clearTimeout,
  fetch: async url => {
    requests.push(String(url));
    if (String(url).includes('/table/')) {
      return {
        ok: true,
        json: async () => ({
          code: 'Ok',
          durations: [
            [0, 8, 20],
            [8, 0, 4],
            [20, 4, 0]
          ],
          distances: [
            [0, 900, 2200],
            [900, 0, 450],
            [2200, 450, 0]
          ]
        })
      };
    }
    return {
      ok: true,
      json: async () => ({
        code: 'Ok',
        routes: [{
          distance: 1400,
          duration: 720,
          geometry: { type: 'LineString', coordinates: [[31.2, 30.1], [31.21, 30.11], [31.22, 30.12]] },
          legs: [{ steps: [{ name: 'طريق الاختبار', distance: 1400, maneuver: { type: 'depart' } }] }]
        }]
      })
    };
  }
};
vm.runInNewContext(source, context, { filename: 'maaref-delivery-routing.js' });

const origin = { lat: 30.1, lng: 31.2 };
const stops = [
  { id: 'dropoff-order-1', type: 'delivery', point: { lat: 30.12, lng: 31.22 }, after: ['pickup-order-1'] },
  { id: 'pickup-order-1', type: 'pickup', point: { lat: 30.11, lng: 31.21 } }
];
const result = await context.window.MaarefRouting.getOptimizedMultiStopRoute(origin, stops);
assert.deepEqual(Array.from(result.orderedStops, stop => stop.id), ['pickup-order-1', 'dropoff-order-1'],
  'route optimization must preserve pickup-before-delivery dependencies');
assert.equal(result.distanceKm, 1.4, 'route distance should come from the final road route');
assert.equal(result.durationMinutes, 12, 'route duration should come from the final road route');
assert.equal(result.stopCount, 2, 'route plan should expose its stop count');
assert.equal(requests.length, 2, 'optimizer should request one road matrix and one final route');

await assert.rejects(
  context.window.MaarefRouting.getOptimizedMultiStopRoute(origin, [
    { id: 'only-stop', point: { lat: 30.11, lng: 31.21 }, after: ['missing-stop'] },
    { id: 'second-stop', point: { lat: 30.12, lng: 31.22 } }
  ]),
  /اعتماد غير صالح/,
  'route optimizer must reject dependencies that reference unknown stops'
);

await assert.rejects(
  context.window.MaarefRouting.getOptimizedMultiStopRoute(origin, [
    { id: 'one', point: { lat: 30.11, lng: 31.21 } }
  ]),
  /مهمتين إلى أربع نقاط/,
  'route optimizer must reject incomplete single-stop batches'
);

console.log('Maaref precedence-aware multi-stop routing tests passed.');
