const assert = require('node:assert/strict');
const root = process.argv[2];
const { CropGeometry } = require(root + '/CropGeometry.js');
const { CropInteraction } = require(root + '/CropInteraction.js');
const { planDecode, renderMatrix, fittedSize } = require(root + '/CropPlan.js');
const { exifOrientation, validateOptions, CropFormat } = require(root + '/CropModel.js');
const near = (a,b) => assert.ok(Math.abs(a-b)<1e-6, a + ' != ' + b);
const labels=['Top-left','Top-right','Bottom-right','Bottom-left','Left-top','Right-top','Right-bottom','Left-bottom'];
const apply=(m,x,y)=>[m[0]*x+m[1]*y+m[2],m[3]*x+m[4]*y+m[5]];
for(let exif=1;exif<=8;exif++){
  assert.equal(exifOrientation(labels[exif-1]),exif);
  assert.equal(exifOrientation(String(exif)),exif);
  const g = new CropGeometry(8064,6048,exif);
  for (const degrees of [0, 41, 90, -33, -90, 170]) {
    const frame=g.fit({centerX:g.width*0.8,centerY:g.height*0.3,width:1440,height:822,degrees});
    const size=g.outputSize(frame,2048,2048);
    const plan=planDecode(g,frame,size);
    assert.equal(plan.region,true);
    const m=renderMatrix(g,frame,size,plan,plan);
    const n=g.matrix(frame,{width:g.rawWidth,height:g.rawHeight},size);
    for(const [x,y] of [[0,0],[42,129],[plan.width,plan.height]]) {
      const a=apply(m,x,y),b=apply(n,x+plan.x,y+plan.y);
      near(a[0],b[0]); near(a[1],b[1]);
    }
    assert.throws(()=>renderMatrix(g,frame,size,plan,{width:3,height:3}));
    const small=planDecode(g,frame,g.outputSize(frame,512,512));
    assert.equal(small.region,false);
    assert.ok(small.width*small.height<=20*1024*1024);
  }
}
const g=new CropGeometry(1800,1200);
const i=new CropInteraction(g,0);
i.layout(400,300);
near(i.box.left,20); near(i.box.top,30);
i.begin({x:20,y:30}); i.move({x:120,y:90}); i.end();
near(i.frame.width,1300); near(i.frame.height,900);
near(i.frame.centerX,1150); near(i.frame.centerY,750);
const old=i.frame;
i.layout(600,300); assert.deepEqual(i.frame,old);
i.reset();
i.layout(400,300);
i.begin({x:150,y:150},{x:250,y:150});
i.move({x:100,y:150},{x:300,y:150}); i.end();
near(i.frame.width,900); near(i.frame.height,600);
i.begin({x:200,y:150}); i.move({x:300,y:150}); i.end();
near(i.frame.centerX,650);
i.quarterTurn(); near(i.frame.degrees,90);
near(i.frame.width,600); near(i.frame.height,900);
i.selectRatio(1); near(i.frame.width,i.frame.height);
i.rotateTo(118,false); i.rotateTo(90,true);
near(i.frame.degrees,90);
i.reset(); assert.deepEqual(i.frame,g.initial(1.5));
for(const ratio of [0, -1, 1, 4/3, 16/9, 9/16]){
  const turn=new CropInteraction(g,ratio);
  turn.layout(390,500);
  const original = turn.frame;
  turn.rotateTo(44,true); turn.rotateTo(0,true);
  near(turn.frame.width,original.width); near(turn.frame.height,original.height);
  for(let n=0;n<4;n++) turn.quarterTurn();
  near(turn.frame.degrees,0);
  near(turn.frame.width,original.width); near(turn.frame.height,original.height);
  turn.rotateTo(-19,true);
  const before=turn.frame.width;
  turn.begin({x:150,y:225},{x:250,y:225});
  turn.move({x:100,y:225},{x:300,y:225}); turn.end();
  turn.rotateTo(0,true); near(turn.frame.width, before/2);
  assert.throws(()=>turn.selectRatio(NaN));
}
const thin=new CropInteraction(new CropGeometry(1,1000),0);
const previous=thin.frame;
assert.throws(()=>thin.rotateTo(40,true));
assert.deepEqual(thin.frame,previous);
thin.quarterTurn();
near(thin.frame.width,1000); near(thin.frame.height,1);
const avatar=new CropInteraction(g,1);
avatar.layout(390,500);
avatar.begin({x:20,y:75}); avatar.move({x:150,y:160}); avatar.end();
near(avatar.frame.width,avatar.frame.height);
assert.deepEqual(fittedSize(4000,3000,1920),{width:1920,height:1440});
assert.deepEqual(fittedSize(200,400,1920),{width:200,height:400});
const o={sourceUri:'file:///x.png',ratio:1,circlePreview:true,circleOutput:true,format:CropFormat.PNG,
 quality:94,maxWidth:1024,maxHeight:1024};
validateOptions(o);
for(const patch of [{quality:101},{maxWidth:-1},{ratio:-2},{ratio:2},{format:CropFormat.JPEG},{outputDir:'rel'}]){
  assert.throws(()=>validateOptions({...o,...patch}));
}
console.log('PASS: region decoding in 48 transforms, free resize, pan, pinch, rotation, reset, orientation and validation.');
