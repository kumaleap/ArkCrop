const assert = require('node:assert/strict');
const { PreviewZoom, PreviewPhase: F } = require(process.argv[2] + '/PreviewZoom.js');
const z = new PreviewZoom();
const p = (x, y, id = 1) => ({ x, y, id });
let now = 0;
const send = (kind, ...points) => z.update(kind, points, now += 30);
const doubleTap = (x, y) => {
  send(F.DOWN, p(x, y)); send(F.UP);
  send(F.DOWN, p(x, y)); assert.equal(send(F.UP), true);
};
const base = {scale:1,x:0,y:0};
const near = (a,b) => assert.ok(Math.abs(a-b) < 1e-6, a+' != '+b);
z.layout(400,400,1);
// At fit, a horizontal drag belongs to paging. A second finger arriving
// after the native pager won must not also zoom the photo.
send(F.DOWN,p(120,200)); send(F.MOVE,p(200,200));
assert.equal(z.ownsTouch,false);
z.pageDrag();
send(F.DOWN,p(180,200),p(220,200,2));send(F.MOVE,p(100,200),p(300,200,2));
assert.deepEqual(z.pose,base);
send(F.UP);
doubleTap(125,150);
assert.deepEqual(z.pose,{scale:2.5,x:112.5,y:75});
send(F.DOWN,p(120,200));
assert.equal(z.ownsTouch,true);
send(F.MOVE,p(-500,900));
assert.deepEqual(z.pose,{scale:2.5,x:-300,y:300});
send(F.UP);assert.equal(z.ownsTouch,false);
doubleTap(80,230);
assert.deepEqual(z.pose,base);
// The source point under the two-finger midpoint stays under it while it moves.
send(F.DOWN,p(80,140));send(F.DOWN,p(80,140),p(180,140,2));
assert.equal(z.ownsTouch,true);
send(F.MOVE,p(60,170),p(260,170,2));
near((160-200-z.pose.x)/z.pose.scale,130-200);
near((170-200-z.pose.y)/z.pose.scale,140-200);
send(F.UP,p(260,170,2));
assert.equal(z.ownsTouch,true);
const before=z.pose;
send(F.MOVE,p(270,190,2));
near(z.pose.x,before.x+10);near(z.pose.y,before.y+20);
send(F.UP);
send(F.DOWN,p(175,200),p(225,200,2));send(F.MOVE,p(2,200),p(398,200,2));
near(z.pose.scale,5);
send(F.MOVE,p(199,200),p(201,200,2));assert.deepEqual(z.pose,base);
send(F.UP,p(199,200));
send(F.MOVE,p(300,200));assert.equal(z.ownsTouch,true);
assert.deepEqual(z.pose,base);
send(F.UP);assert.equal(z.ownsTouch,false);
send(F.DOWN,p(50,200));assert.equal(z.ownsTouch,false);send(F.CANCEL);
for (const ratio of [0.25, 2/3, 1, 1.5, 4]) {
  z.reset();z.layout(400,400,ratio);doubleTap(200,200);
  send(F.DOWN,p(200,200));send(F.MOVE,p(1000,-1000));
  near(z.pose.x,Math.max(0,Math.min(400,400*ratio)*1.25-200));
  near(z.pose.y,-Math.max(0,Math.min(400,400/ratio)*1.25-200));
  send(F.CANCEL);
  assert.equal(z.ownsTouch,false);
}
z.reset();send(F.DOWN,p(200,200));send(F.UP);now+=500;
send(F.DOWN,p(200,200));send(F.UP);assert.deepEqual(z.pose,base);
z.reset();send(F.DOWN,p(200,200));send(F.UP);assert.deepEqual(z.pose,base);
console.log('PASS: preview focus, pinch transitions, double tap, panning, bounds, paging and cancellation.');
