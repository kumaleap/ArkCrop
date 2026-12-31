const assert = require('node:assert/strict');
const root = process.argv[2];
const { CropGeometry } = require(root + '/CropGeometry.js');
const { CropInteraction } = require(root + '/CropInteraction.js');
const { CropControls, validateOptions, CropFormat } = require(root + '/CropModel.js');
const { CropTaps, tweenPose, samePose, shorterAngle } = require(root + '/CropMotion.js');
const near = (a,b) => assert.ok(Math.abs(a-b)<1e-5, a+' != '+b);
const point = (x,y) => ({x,y});
const pose = i => ({box:i.box,frame:i.visibleFrame});
const geometry = new CropGeometry(1800,1200);
const model = (options={},ratio=0) => {
  const i = new CropInteraction(geometry,ratio,new CropControls(options));
  i.layout(400,300);
  return i;
};
const pinch = (i, a, b) => {
  i.begin(point(150,150),point(250,150));
  i.move(a,b);
  i.end();
};
const options = {sourceUri:'file:///fixture.png',quality:90,format:CropFormat.JPEG,
  maxWidth:512,maxHeight:512,circlePreview:false,circleOutput:false,ratio:0};
for (const values of [{animationDuration:-1},{animationDuration:NaN},{animationDuration:1.2},
  {maxScaleMultiplier:0.99},{maxScaleMultiplier:Infinity}]) {
  assert.throws(()=>validateOptions({...options,...values}));
}
validateOptions({...options,animationDuration:0,maxScaleMultiplier:1});
const avatar = new CropControls({circlePreview:true,ratio:1});
assert.ok(!avatar.rotateEnabled && !avatar.freeStyleCropEnabled && avatar.gridOnGestureOnly && avatar.doubleTapZoom);
assert.equal(new CropControls({circlePreview:true,rotateEnabled:true}).rotateEnabled,true);
const locked = model({scaleEnabled:false,rotateEnabled:false,freeStyleCropEnabled:false},0);
assert.equal(locked.ratio,-1);
assert.throws(()=>locked.selectRatio(0));
locked.doubleTap(point(130,100));
pinch(locked,point(100,200),point(300,100));
near(locked.frame.width,1800);
near(locked.frame.degrees,0);
const pinchOnly = model({doubleTapZoom:false,rotateEnabled:false});
pinchOnly.doubleTap(point(50,50));
near(pinchOnly.frame.width,1800);
pinch(pinchOnly,point(200,50),point(200,250));
near(pinchOnly.frame.degrees,0);
near(pinchOnly.frame.width,900);
const twist = model({rotateEnabled:true});
pinch(twist,point(150,149),point(250,151));
near(twist.frame.degrees,0);
pinch(twist,point(200,50),point(200,250));
near(twist.frame.degrees,90);
const tiny=model({maxScaleMultiplier:3});
tiny.begin(point(20,30));tiny.move(point(330,220));tiny.end();
const tinyWidth=tiny.frame.width;
tiny.begin(point(200,150));tiny.move(point(240,170));tiny.end();
near(tiny.frame.width,tinyWidth);
const interrupt=model();
interrupt.begin(point(20,30));interrupt.move(point(170,125));
const dragPose=pose(interrupt);
interrupt.end();
interrupt.interrupt(tweenPose(dragPose,pose(interrupt),0.2));
interrupt.begin(point(200,150));interrupt.end();
near(interrupt.box.left+interrupt.box.width/2,200);
const taps = new CropTaps();
const tap = (x,y,t) => {taps.down(point(x,y),t);return taps.up(t+45)};
assert.equal(tap(90,90,0),undefined);
assert.deepEqual(tap(96,92,120),point(96,92));
assert.equal(tap(90,90,500),undefined);
assert.equal(tap(90,90,1000),undefined);
assert.equal(tap(190,190,1200),undefined);
taps.down(point(190,190),1320);taps.move(point(225,180));
assert.equal(taps.up(1400),undefined);
assert.equal(tap(190,190,1450),undefined);
taps.cancel();
assert.equal(tap(190,190,1580),undefined);
const zoomed = model({maxScaleMultiplier:3});
const a = point(110,90);
const anchor = geometry.sourcePoint(zoomed.frame,0.25,0.25);
for(let k=1;k<=5;k++){
  const before = pose(zoomed);
  zoomed.doubleTap(a);
  near(zoomed.frame.width,1800/Math.pow(3,k/5));
  for(const t of [0,0.1,0.6,1]){
    const q=tweenPose(before,pose(zoomed),t);
    const pt=geometry.sourcePoint(q.frame,0.25,0.25);
    near(pt.x,anchor.x);near(pt.y,anchor.y);
  }
}
zoomed.doubleTap(a); near(zoomed.frame.width,1800);
for(let k=0;k<3;k++) pinch(zoomed,point(0,150),point(400,150));
near(zoomed.frame.width,600);
zoomed.begin(point(150,150),point(250,150));
zoomed.move(point(199,150),point(201,150));
assert.ok(zoomed.visibleFrame.width > zoomed.frame.width);
near(zoomed.frame.width,1800);
zoomed.end();
const bounce=model();
bounce.begin(point(200,150));bounce.move(point(350,240));
assert.ok(bounce.visibleFrame.centerX < bounce.frame.centerX);
near(bounce.frame.centerX,900);
const pulled=pose(bounce);
bounce.end();
assert.ok(!samePose(pulled,pose(bounce)));
assert.ok(samePose(tweenPose(pulled,pose(bounce),1),pose(bounce)));
assert.deepEqual(bounce.visibleFrame,bounce.frame);
for (const recenter of [false,true]) {
  const i=model({cropDragSmoothToCenter:recenter});
  i.begin(point(20,30));i.move(point(130,110));
  const from=pose(i);
  i.end();
  const end=pose(i);
  if(recenter) near(end.box.left+end.box.width/2,200);
  else assert.deepEqual(from.box,end.box);
  for(let t=0;t<=1;t+=0.05) near(tweenPose(from,end,t).frame.width,end.frame.width);
  i.selectRatio(9/16);
  for(let t=0;t<=1;t+=0.05){
    const q=tweenPose(end,pose(i),t);
    near(q.box.width/q.box.height,q.frame.width/q.frame.height);
  }
  i.reset(); near(i.frame.width,1800);
}
near(shorterAngle(270),-90);
near(shorterAngle(-356),4);
console.log('PASS: gesture switches, tap timing, 5-step focus zoom, limits, overscroll, grid defaults, recentering and animation.');
