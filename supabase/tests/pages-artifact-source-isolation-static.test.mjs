import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const workflow = readFileSync('.github/workflows/deploy-pages.yml', 'utf8');
const lines = workflow.split(/\r?\n/).filter((line) => line.includes('rsync -av'));
const rootCopy = lines.find((line) => line.includes('./ _site/'));
const previewCopy = lines.find((line) => line.includes('preview-source/ _site/preview/'));
const commercialCopy = lines.find((line) => line.includes('commercial-source/ _site/preview-commercial/'));

assert.ok(rootCopy, 'The root Pages artifact copy must exist.');
assert.ok(rootCopy.includes("--exclude='commercial-source'"), 'The root Pages artifact must exclude the commercial source checkout.');
assert.ok(previewCopy, 'The integration preview copy must exist.');
assert.ok(previewCopy.includes("--exclude='commercial-source'"), 'The integration preview artifact must exclude the commercial source checkout.');
assert.ok(commercialCopy, 'The commercial preview must remain available in its isolated preview-commercial path.');
assert.ok(!commercialCopy.includes('_site/preview/'), 'The commercial source must not be copied into the general preview path.');

console.log('Pages artifact source isolation OK.');
