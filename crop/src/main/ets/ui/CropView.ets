import { CropController } from '../CropController';
import { displaySync } from '@kit.ArkGraphics2D';
import { CropBox, CropPose, CropTaps, samePose, tweenPose } from '../core/CropMotion';
import { CropPoint } from '../core/CropGeometry';
import { CropFormat } from '../core/CropModel';

@Component
export struct CropView {
  controller?: CropController;
  onChange: () => void = () => {};
  private canvas: CanvasRenderingContext2D = new CanvasRenderingContext2D(new RenderingContextSettings(true));
  private ready: boolean = false;
  private sync?: displaySync.DisplaySync;
  private last?: CropPose;
  private from?: CropPose;
  private started: number = 0;
  private taps: CropTaps = new CropTaps();
  private adjusting: boolean = false;
  private firstId: number = -1;
  private secondId: number = -1;
  private widthVp: number = 0;
  private heightVp: number = 0;
  private checker?: CanvasPattern;
  private tile?: ImageBitmap;

  aboutToAppear(): void {
    if (this.controller) {
      this.controller.onDraw = (animate: boolean = false, adjusting: boolean = false) => {
        this.adjusting = adjusting;
        this.update(animate);
      };
    }
  }

  aboutToDisappear(): void {
    this.ready = false;
    this.stopAnimation();
    this.last = undefined;
    this.taps.cancel();
    this.checker = undefined;
    this.tile?.close();
    this.tile = undefined;
    if (this.controller) { this.controller.onDraw = undefined; }
  }

  private stopAnimation(): void {
    this.from = undefined;
    if (this.sync) {
      this.sync.stop();
      this.sync.off('frame');
      this.sync = undefined;
    }
  }

  private update(animate: boolean): void {
    this.stopAnimation();
    const i = this.controller?.interaction;
    if (animate && this.ready && this.last && i && i.controls.animationDuration > 0 &&
      !samePose(this.last, { frame: i.frame, box: i.box })) {
      this.from = this.last;
      this.started = Date.now();
      this.sync = displaySync.create();
      this.sync.on('frame', () => this.paint());
      this.sync.start();
    } else {
      this.paint();
    }
  }

  // Paint only behind the transformed image, keeping the rest of the stage
  // dark. The PNG checker is fixed in screen space while zooming and rotating.
  private paintBackground(width: number, height: number): void {
    const ctx = this.canvas;
    ctx.save();
    if (this.controller?.options.format === CropFormat.JPEG) {
      ctx.fillStyle = '#FFFFFF';
      ctx.fillRect(0, 0, width, height);
    } else {
      if (!this.tile) {
        const tile = new OffscreenCanvas(24, 24);
        const brush = tile.getContext('2d');
        brush.fillStyle = '#E2E6E8';
        brush.fillRect(0, 0, 24, 24);
        brush.fillStyle = '#C3CED0';
        brush.fillRect(0, 0, 12, 12);
        brush.fillRect(12, 12, 12, 12);
        this.tile = tile.transferToImageBitmap();
        this.checker = ctx.createPattern(this.tile, 'repeat') ?? undefined;
      }
      ctx.beginPath();
      ctx.rect(0, 0, width, height);
      ctx.clip();
      ctx.resetTransform();
      ctx.fillStyle = this.checker ?? '#E2E6E8';
      ctx.fillRect(0, 0, ctx.width, ctx.height);
    }
    ctx.restore();
  }

  private paint(): void {
    const interaction = this.controller?.interaction;
    const preview = this.controller?.preview;
    const ctx = this.canvas;
    if (!this.ready || !interaction || !preview || ctx.width < 1 || ctx.height < 1) {
      this.stopAnimation();
      return;
    }
    const w = ctx.width;
    const h = ctx.height;
    if (w !== this.widthVp || h !== this.heightVp) {
      this.widthVp = w;
      this.heightVp = h;
      this.stopAnimation();
      interaction.layout(w, h);
    }
    let pose: CropPose = { frame: interaction.visibleFrame, box: interaction.box };
    if (this.from) {
      const progress = (Date.now() - this.started) / interaction.controls.animationDuration;
      if (progress >= 1) {
        this.stopAnimation();
      } else {
        pose = tweenPose(this.from, pose, progress);
        const source = this.from.frame;
        if (source.degrees !== interaction.frame.degrees ||
          Math.abs(source.width / source.height - interaction.frame.width / interaction.frame.height) > 1e-6) {
          try {
            pose = { frame: interaction.geometry.fit(pose.frame), box: pose.box };
          } catch (_) {
            // Very thin images can have no whole-pixel crop at an intermediate angle.
          }
        }
      }
    }
    this.last = pose;
    const b = pose.box;
    const tw = Math.max(1, Math.round(b.width));
    const th = Math.max(1, Math.round(b.height));
    const m = interaction.geometry.previewMatrix(pose.frame, preview.size, { width: tw, height: th });
    ctx.fillStyle = '#0D1114';
    ctx.fillRect(0, 0, w, h);
    ctx.save();
    ctx.translate(b.left, b.top);
    ctx.scale(b.width / tw, b.height / th);
    ctx.translate(m[2], m[5]);
    ctx.transform(m[0], m[3], m[1], m[4], 0, 0);
    this.paintBackground(preview.size.width, preview.size.height);
    ctx.drawImage(preview.pixels, 0, 0, preview.size.width, preview.size.height);
    ctx.restore();
    this.drawMask(b, w, h);
  }

  private traceWindow(b: CropBox): void {
    if (this.controller?.options.circlePreview) {
      this.canvas.moveTo(b.left + b.width, b.top + b.height / 2);
      this.canvas.arc(b.left + b.width / 2, b.top + b.height / 2, b.width / 2, 0, 2 * Math.PI);
    } else {
      this.canvas.rect(b.left, b.top, b.width, b.height);
    }
  }

  private drawMask(b: CropBox, w: number, h: number): void {
    const ctx = this.canvas;
    ctx.save();
    ctx.beginPath();
    ctx.rect(0, 0, w, h);
    this.traceWindow(b);
    ctx.fillStyle = 'rgba(4,9,13,0.72)';
    ctx.fill('evenodd');
    ctx.beginPath();
    this.traceWindow(b);
    ctx.lineWidth = 1.4;
    ctx.strokeStyle = '#FFFFFF';
    ctx.stroke();
    const controls = this.controller?.controls;
    if (controls?.showCropGrid && (!controls.gridOnGestureOnly || this.controller?.interaction?.active ||
      this.adjusting || this.from)) {
      ctx.save();
      ctx.clip();
      ctx.beginPath();
      for (let i = 1; i <= 2; i++) {
        const x = b.left + b.width * i / 3;
        const y = b.top + b.height * i / 3;
        ctx.moveTo(x, b.top);
        ctx.lineTo(x, b.top + b.height);
        ctx.moveTo(b.left, y);
        ctx.lineTo(b.left + b.width, y);
      }
      ctx.lineWidth = 0.8;
      ctx.strokeStyle = 'rgba(255,255,255,0.54)';
      ctx.stroke();
      ctx.restore();
    }
    if (this.controller?.interaction?.ratio === 0) {
      ctx.beginPath();
      ctx.lineWidth = 3.5;
      ctx.strokeStyle = '#FFFFFF';
      const arm = Math.min(18, b.width / 4, b.height / 4);
      for (let k = 0; k < 4; k++) {
        const sx = k % 2 === 0 ? 1 : -1;
        const sy = k < 2 ? 1 : -1;
        const x = b.left + (sx < 0 ? b.width : 0);
        const y = b.top + (sy < 0 ? b.height : 0);
        ctx.moveTo(x + sx * arm, y);
        ctx.lineTo(x, y);
        ctx.lineTo(x, y + sy * arm);
      }
      ctx.stroke();
    }
    ctx.restore();
  }

  private pointer(event: TouchEvent): void {
    const interaction = this.controller?.interaction;
    if (!interaction) {
      return;
    }
    const now = Date.now();
    // On some devices the just-released pointer is still in touches.
    const touches = event.type === TouchType.Up ?
      event.touches.filter((p: TouchObject) => !event.changedTouches.some((q: TouchObject) => p.id === q.id)) :
      event.touches;
    if (event.type === TouchType.Cancel || touches.length === 0) {
      const tap = event.type === TouchType.Up ? this.taps.up(now) : undefined;
      if (event.type === TouchType.Cancel) {
        this.taps.cancel();
      }
      this.firstId = -1;
      this.secondId = -1;
      interaction.end();
      if (tap) {
        interaction.doubleTap(tap);
      }
      this.update(true);
      this.onChange();
      return;
    }
    const primary = touches.find((p: TouchObject) => p.id === this.firstId) ?? touches[0];
    const secondary = touches.find((p: TouchObject) => p.id === this.secondId && p.id !== primary.id) ??
      touches.find((p: TouchObject) => p.id !== primary.id);
    const first: CropPoint = { x: primary.x, y: primary.y };
    let second: CropPoint | undefined;
    if (secondary) {
      second = { x: secondary.x, y: secondary.y };
    }
    if (second || event.type === TouchType.Up) {
      this.taps.cancel();
    } else if (event.type === TouchType.Down) {
      this.taps.down(first, now);
    } else {
      this.taps.move(first);
    }
    if (event.type !== TouchType.Move || primary.id !== this.firstId || (secondary?.id ?? -1) !== this.secondId) {
      if (this.from && this.last) {
        interaction.interrupt(this.last);
      }
      this.stopAnimation();
      this.firstId = primary.id;
      this.secondId = secondary?.id ?? -1;
      interaction.begin(first, second, event.type !== TouchType.Up);
      this.paint();
    } else {
      try {
        interaction.move(first, second);
        this.paint();
      } catch (_) {
        interaction.end();
        this.update(true);
      }
    }
  }

  build() {
    Canvas(this.canvas)
      .width('100%').height('100%')
      .onReady(() => {
        this.ready = true;
        this.paint();
      })
      .onAreaChange(() => this.paint())
      .onTouch((event: TouchEvent) => this.pointer(event))
      .accessibilityText('裁剪图片，单指拖动' + (this.controller?.controls.scaleEnabled ? '，双指缩放' : '') +
        (this.controller?.controls.rotateEnabled ? '，双指旋转' : ''))
  }
}
