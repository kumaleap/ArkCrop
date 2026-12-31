const assert = require('node:assert/strict');
const root = process.argv[2];
const { CropGeometry } = require(root + '/CropGeometry.js');
const { CropInteraction } = require(root + '/CropInteraction.js');
const { CropBatch } = require(root + '/CropBatch.js');
const { planExport, planDecode } = require(root + '/CropPlan.js');
const { files, images, jobs } = require(root + '/platform.js');

for (let exif = 1; exif <= 8; exif++) {
  const g = new CropGeometry(1800, 1200, exif);
  const i = new CropInteraction(g, -1);
  for (let n = 1; n <= 4; n++) {
    i.quarterTurn();
    const before = { ...i.frame };
    i.selectRatio(-1);
    assert.deepEqual(i.frame, before);
    const ratio = n % 2 ? g.height / g.width : g.width / g.height;
    i.selectRatio(1);
    i.selectRatio(-1);
    assert.ok(Math.abs(i.frame.width / i.frame.height - ratio) < 1e-8);
  }
  i.rotateTo(-90, true);
  i.selectRatio(1);
  i.selectRatio(-1);
  assert.ok(Math.abs(i.frame.width / i.frame.height - g.height / g.width) < 1e-8);
}

const large = new CropGeometry(8000, 6000);
const square = large.initial(1);
const avatar = planExport(large, square, 4096, 4096);
assert.deepEqual(avatar.size, { width: 3965, height: 3965 });
assert.throws(() => planDecode(large, square, { width: 3966, height: 3966 }));
assert.deepEqual(planExport(large, square, 2048, 2048).size, { width: 2048, height: 2048 });
assert.deepEqual(planExport(large, large.initial(4 / 3), 4096, 4096).size, { width: 4096, height: 3072 });
const detail = planExport(large, { ...square, width: 4096, height: 4096 }, 4096, 4096);
assert.ok(detail.decode.region);
assert.equal(detail.size.width, 4096);
for (const [w,h] of [[8000,6000], [12000,9000], [40000,1000], [40000,1], [1024,1024]]) {
  for (const exif of [1,6]) {
    const g = new CropGeometry(w,h,exif);
    for (const ratio of [1, g.width/g.height]) {
      for (const [mw,mh] of [[8192,8192],[4096,4096],[4000,2700],[1,1]]) {
        const f = g.initial(ratio);
        const {size,decode} = planExport(g,f,mw,mh);
        assert.ok(size.width <= mw && size.height <= mh && size.width*size.height <= 16*1024*1024);
        assert.ok(decode.width*decode.height <= 20*1024*1024 && Math.max(decode.width,decode.height) <= 10000);
        assert.deepEqual(planDecode(g,f,size),decode);
      }
    }
  }
}
console.log('PASS: rotated original ratio, EXIF, high-resolution budgets, panoramas and precise region crops.');

const options = sourceUri => ({ sourceUri, maxWidth: 4096, maxHeight: 4096, ratio: 0,
  format: 'image/jpeg', quality: 94, circlePreview: false, circleOutput: false });

async function retry(uri, change, reuse) {
  images.clear();
  files.clear();
  images.set('/a', 'local');
  images.set(uri, 'old');
  const batch = new CropBatch([options(uri), options('/b')]);
  try {
    await batch.load();
    await assert.rejects(batch.exportAll('/tmp'), /Missing input/);
    const [old] = files.keys();
    assert.ok(old);
    if (change) images.set(uri, 'new');
    batch.select(0);
    await batch.load();
    images.set('/b', 'second');
    batch.select(1);
    await batch.load();
    const results = await batch.exportAll('/tmp', position => {
      if (position === 1) {
        batch.current.rotate90();
        batch.current.options.quality = 50;
      }
    });
    assert.equal(results[0].outputUri === old, reuse);
    assert.equal(files.has(old), reuse);
    assert.equal(files.get(results[0].outputUri), images.get(uri));
    assert.equal(results[1].result.crop.degrees, 0);
    assert.equal(jobs[jobs.length - 1].options.quality, 94);
    assert.equal(batch.current.interaction.frame.degrees, 90);
  } finally {
    batch.release();
  }
}

(async () => {
  await retry('/a', false, true);
  await retry('/a', true, false);
  // Provider URI has the same path as an unrelated local file.
  await retry('file://media/a', true, false);
  console.log('PASS: retry reuse, same-size input replacement, external URI and batch snapshot before progress.');
})().catch(e => { console.error(e); process.exitCode = 1; });
