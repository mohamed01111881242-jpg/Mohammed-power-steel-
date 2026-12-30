import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const source = readFileSync('restaurant.html', 'utf8');
const stageHandler = source.match(/\$\('#ordersList'\)\.addEventListener\('click',[\s\S]*?\n/);
assert.ok(stageHandler, 'Restaurant order action handler must exist');
assert.match(source, /\['confirmed','preparing'\]\.includes\(x\.order_status\)\?'<button data-send-courier=/,
  'Accepted and preparing orders must expose the immediate courier request action');
assert.match(source, /اطلب مندوب دلوقتي/,
  'The restaurant action must be clearly labelled for immediate courier dispatch');
assert.match(source, /ds\.courier_eta_minutes/,
  'The order card must display a courier ETA when the trusted status RPC supplies it');
assert.match(source, /ds\.courier_distance_km/,
  'The order card must display courier distance when the trusted status RPC supplies it');
assert.doesNotMatch(source, /if\(stage==='ready'\)\{try\{await createRestaurantCourierTask/,
  'Courier dispatch must no longer be triggered automatically only when food is marked ready');
assert.match(source, /زمن الوصول على الطريق غير متاح حاليًا/,
  'The UI must not imply a road ETA when the trusted status RPC has no ETA value');
console.log('Restaurant on-demand courier UI safeguards OK.');
