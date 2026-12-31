const assert = require('node:assert/strict');
const { CropGeometry } = require(process.argv[2]);
function near(actual, expected) {
  assert.ok(Number.isFinite(actual) && Math.abs(actual-expected) < 1e-7,
    'got '+ actual + ', expected ' + expected);
}
const apply = (m,x,y) => [m[0]*x + m[1]*y + m[2], m[3]*x + m[4]*y + m[5]];
const corners = [[0,0],[1,0],[1,1],[0,1]];
// Raw corner order (TL TR BR BL) mapped to upright edges. Values cross-checked
// separately from the code that generates the matrices.
const orientations = ['0123','1032','2301','3210','0321','1230','2103','3012'];
const raw = {width:4031,height:3023};
const small = {width:504,height:378};
const target = {width:913,height:755};
let cases=0;
for (let exif=1; exif<=8; exif++) {
  const g = new CropGeometry(raw.width,raw.height,exif);
  const upright = {width:g.width, height:g.height};
  const full = g.initial(g.width/g.height);
  const natural = g.matrix(full,raw,upright);
  corners.forEach(([u,v],i) => {
    const [x,y] = apply(natural,u*raw.width,v*raw.height);
    const [a,b] = corners[Number(orientations[exif-1][i])];
    near(x,a*g.width);
    near(y,b*g.height);
  });
  for (const ratio of [1, 9/16, 16/9, 3/4, 4/3]) {
    for (const turn of [0, 2.5, 33, 45, 89.99, 90, 136, 180, 270, -27, -90, 721]) {
      for (const [cx,cy] of [[0,0],[0,1],[1,1],[1,0],[0.5,0.5]]) {
        for (const zoom of [0.7,1,3.5]) {
          const base = g.initial(ratio);
          const state = g.gesture(base,{x:0.5,y:0.5},{x:cx,y:cy},zoom,turn);
          const fitted = g.fit(state);
          for(const key of ['centerX','centerY','width','height','degrees']) near(fitted[key],state[key]);
          near(state.width/state.height,ratio);
          const largeOut = g.outputSize(state,2048,1536);
          assert.ok(largeOut.width<=2048 && largeOut.height<=1536);
          const out = g.matrix(state,raw,largeOut);
          const prev = g.matrix(state,small,target);
          // Both full and downsampled decodes must map the same raw point to
          // identical relative output coordinates, even with odd source sizes.
          for(const [u,v] of [...corners,[0.25,0.6]]) {
            const p=g.sourcePoint(state,u,v);
            assert.ok(p.x>=-1e-7 && p.x<=g.width+1e-7 && p.y>=-1e-7 && p.y<=g.height+1e-7);
            const a=natural[0], b=natural[1], d=natural[3], e=natural[4];
            const x=a*(p.x-natural[2])+d*(p.y-natural[5]);
            const y=b*(p.x-natural[2])+e*(p.y-natural[5]);
            const [ox,oy]=apply(out,x,y);
            const [px,py]=apply(prev,x*small.width/raw.width,y*small.height/raw.height);
            near(ox/largeOut.width,u); near(oy/largeOut.height,v);
            near(px/target.width,u); near(py/target.height,v);
          }
          cases++;
        }
      }
    }
  }
}
const g = new CropGeometry(4000,3000);
const square = g.initial(1);
assert.deepEqual(g.outputSize(square,5000,5000),{width:3000,height:3000});
assert.deepEqual(g.outputSize(square,1024,512),{width:512,height:512});
const moved = g.gesture(square,{x:0.5,y:0.5},{x:0.75,y:0.5},2,0);
near(moved.centerX,1625); near(moved.centerY,1500);
near(g.sourcePoint(moved,0.75,0.5).x,2000);
const turned = g.gesture(square,{x:0.5,y:0.5},{x:0.5,y:0.5},1,90);
const [rightX,rightY] = apply(g.matrix(turned,{width:4000,height:3000},
  {width:300,height:300}),3000,1500);
near(rightX,150); near(rightY,250);
assert.throws(()=>new CropGeometry(0,20));
assert.throws(()=>new CropGeometry(300,100,9));
assert.throws(()=>g.initial(Infinity));
assert.throws(()=>g.initial(0));
assert.throws(()=>g.outputSize(square,0,512));
assert.throws(()=>g.fit({...square,centerY:NaN}));
assert.throws(()=>g.gesture(square,{x:0,y:0},{x:0,y:0},0,25));
console.log('PASS: '+cases+' preview/export transformations, 8 EXIF orientations, anchor, rotation, sizes and invalid input.');
