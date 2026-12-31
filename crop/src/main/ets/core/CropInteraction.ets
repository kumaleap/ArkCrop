import { CropGeometry, CropPoint, CropState } from './CropGeometry';
import { CropControls } from './CropModel';
import { CropBox, CropPose, shorterAngle } from './CropMotion';

// Apply resistance in screen units so overscroll feels the same at any zoom.
function resistance(delta: number, limit: number): number {
  return delta / (2.5 + Math.abs(delta) / limit);
}

function clamp(v: number, min: number, max: number): number {
  return Math.max(min, Math.min(max, v));
}

function local(box: CropBox, p: CropPoint): CropPoint {
  return { x: (p.x - box.left) / box.width, y: (p.y - box.top) / box.height };
}

function midpoint(a: CropPoint, b: CropPoint): CropPoint {
  return { x: (a.x + b.x) / 2, y: (a.y + b.y) / 2 };
}

function distance(a: CropPoint, b: CropPoint): number {
  return Math.max(1, Math.hypot(a.x - b.x, a.y - b.y));
}

function angle(a: CropPoint, b: CropPoint): number {
  return Math.atan2(b.y - a.y, b.x - a.x) * 180 / Math.PI;
}

class TouchBase {
  base: CropState;
  box: CropBox;
  first: CropPoint;
  second?: CropPoint;
  edgeX: number = 0;
  edgeY: number = 0;

  constructor(state: CropState, box: CropBox, start: CropPoint, second?: CropPoint) {
    this.base = state;
    this.box = box;
    this.first = start;
    this.second = second;
  }
}

// Pointer coordinates and the frame are in vp. Draft geometry is always in
// upright source pixels, so window resizing never changes the crop.
export class CropInteraction {
  readonly geometry: CropGeometry;
  readonly initialRatio: number;
  frame: CropState;
  ratio: number;
  box: CropBox = { left: 0, top: 0, width: 1, height: 1 };
  private viewWidth: number = 1;
  private viewHeight: number = 1;
  private touch?: TouchBase;
  readonly controls: CropControls;
  private dragFrame?: CropState;
  private pendingCenter: boolean = false;

  get visibleFrame(): CropState {
    return this.dragFrame ?? this.frame;
  }

  get active(): boolean {
    return this.touch !== undefined;
  }

  // Keep the requested area across consecutive rotations. A temporary fit
  // at 45° must not permanently shrink the crop when the angle returns to 0°.
  private rotationBase?: CropState;
  private swapped: boolean = false;

  constructor(geometry: CropGeometry, ratio: number, controls: CropControls = new CropControls()) {
    this.controls = controls;
    if (ratio === 0 && !controls.freeStyleCropEnabled) {
      ratio = -1;
    }
    this.geometry = geometry;
    this.initialRatio = ratio;
    this.ratio = ratio;
    this.frame = geometry.initial(ratio > 0 ? ratio : geometry.width / geometry.height);
  }

  layout(width: number, height: number): void {
    if (this.viewWidth === width && this.viewHeight === height) {
      return;
    }
    this.viewWidth = Math.max(1, width);
    this.viewHeight = Math.max(1, height);
    this.end(true);
  }

  private centerFrame(): void {
    const w = Math.max(1, this.viewWidth - 40);
    const h = Math.max(1, this.viewHeight - 40);
    const k = Math.min(w / this.frame.width, h / this.frame.height);
    const width = this.frame.width * k;
    const height = this.frame.height * k;
    this.box = { left: (this.viewWidth - width) / 2, top: (this.viewHeight - height) / 2, width, height };
  }

  private clearRotation(): void {
    this.rotationBase = undefined;
    this.swapped = false;
  }

  reset(): void {
    this.clearRotation();
    this.ratio = this.initialRatio;
    this.frame = this.geometry.initial(this.ratio > 0 ? this.ratio : this.geometry.width / this.geometry.height);
    this.end(true);
  }

  selectRatio(ratio: number): void {
    if (!Number.isFinite(ratio) || (ratio < 0 && ratio !== -1)) {
      throw new Error('无效的裁剪比例');
    }
    if (ratio === 0) {
      if (!this.controls.freeStyleCropEnabled) {
        throw new Error('当前已禁用自由裁剪');
      }
      this.clearRotation();
      this.ratio = 0;
      this.end(true);
      return;
    }
    const f = this.frame;
    const g = this.geometry;
    // The EXIF-upright image may have been turned again in the editor.
    // Use the nearest quarter turn, even after a pan cleared rotationBase.
    const angle = Math.abs(f.degrees % 180);
    const sideways = angle > 45 && angle < 135;
    const original = sideways ? g.height / g.width : g.width / g.height;
    const r = ratio > 0 ? ratio : original;
    if (this.ratio === ratio && (Math.abs(f.width / f.height - r) < 1e-9 || angle === 45 || angle === 135)) {
      return;
    }
    this.clearRotation();
    const width = Math.max(f.width, f.height * r);
    this.frame = g.fit({ centerX: f.centerX, centerY: f.centerY, width: width,
      height: width / r, degrees: f.degrees });
    this.ratio = ratio;
    this.end(true);
  }

  private rotated(degrees: number, swap: boolean): CropState {
    const f = this.rotationBase ?? this.frame;
    const next = this.geometry.fit({ centerX: f.centerX, centerY: f.centerY,
      width: swap ? f.height : f.width, height: swap ? f.width : f.height, degrees: degrees });
    this.rotationBase = f;
    return next;
  }

  quarterTurn(): void {
    const swap = this.ratio <= 0 && !this.swapped;
    this.frame = this.rotated(this.frame.degrees + 90, swap);
    this.swapped = swap;
    this.end(true);
  }

  rotateTo(degrees: number, done: boolean): void {
    this.frame = this.rotated(degrees, this.swapped);
    if (done) {
      this.end(false);
    }
  }

  // Start the next gesture where an in-flight zoom/recenter is visible. During
  // a ratio switch the final ratio remains authoritative.
  interrupt(pose: CropPose): void {
    const f = pose.frame;
    if (Math.abs(f.width / f.height - this.frame.width / this.frame.height) > 1e-6) {
      return;
    }
    try {
      const ratio = f.width / f.height;
      const minimum = this.minimumWidth(this.fullWidth(ratio, f.degrees), ratio);
      const width = Math.max(f.width, Math.min(this.frame.width, minimum));
      this.frame = this.geometry.fit({ centerX: f.centerX, centerY: f.centerY, width: width,
        height: width / ratio, degrees: f.degrees });
      this.pendingCenter = this.controls.cropDragSmoothToCenter && this.ratio === 0;
      this.box = pose.box;
      this.clearRotation();
    } catch (_) {
      // Keep the valid destination if the intermediate crop is subpixel.
    }
  }

  begin(first: CropPoint, second?: CropPoint, allowResize: boolean = true): void {
    // A change of pointer count starts from committed bounds, never from
    // temporary elastic overzoom.
    const t = new TouchBase(this.frame, this.box, first, second);
    this.touch = t;
    if (this.ratio !== 0 || second || !allowResize) {
      return;
    }
    const x = first.x - t.box.left;
    const y = first.y - t.box.top;
    const slop = 24;
    const hitX = Math.min(slop, t.box.width / 3);
    const hitY = Math.min(slop, t.box.height / 3);
    if (x >= -slop && x <= t.box.width + slop && y >= -slop && y <= t.box.height + slop) {
      t.edgeX = Math.abs(x) <= hitX ? -1 : (Math.abs(x - t.box.width) <= hitX ? 1 : 0);
      t.edgeY = Math.abs(y) <= hitY ? -1 : (Math.abs(y - t.box.height) <= hitY ? 1 : 0);
    }
  }

  move(first: CropPoint, second?: CropPoint): void {
    const t = this.touch;
    if (!t || (!!second !== !!t.second)) {
      this.begin(first, second);
      return;
    }
    this.clearRotation();
    if (t.edgeX !== 0 || t.edgeY !== 0) {
      this.resize(t, first);
      return;
    }
    let a = t.first;
    let b = first;
    let zoom = 1;
    let turn = 0;
    if (t.second && second) {
      if (this.controls.scaleEnabled) {
        zoom = clamp(distance(first, second) / distance(t.first, t.second), 0.01, 1000);
      }
      if (this.controls.rotateEnabled) {
        const delta = shorterAngle(angle(first, second) - angle(t.first, t.second));
        // Ignore small changes in the angle between fingers during a pinch.
        turn = delta * clamp((Math.abs(delta) - 2) / 4, 0, 1);
      }
      a = midpoint(t.first, t.second);
      b = midpoint(first, second);
    }
    this.transform(t.base, local(t.box, a), local(t.box, b), zoom, turn, true);
  }

  // At each angle the largest covered rectangle defines 1x. Every gesture
  // shares this reference; starting a new pinch cannot compound the limit.
  private fullWidth(ratio: number, degrees: number): number {
    const rad = degrees * Math.PI / 180;
    const c = Math.abs(Math.cos(rad));
    const s = Math.abs(Math.sin(rad));
    return Math.min(this.geometry.width / (c + s / ratio), this.geometry.height / (s + c / ratio));
  }

  private minimumWidth(full: number, ratio: number): number {
    return Math.min(full, Math.max(full / this.controls.maxScaleMultiplier, 8 * Math.max(1, ratio)));
  }

  private transform(base: CropState, start: CropPoint, finish: CropPoint, zoom: number, turn: number,
    elastic: boolean): void {
    const degrees = base.degrees + turn;
    const ratio = base.width / base.height;
    const full = this.fullWidth(ratio, degrees);
    // A manual edge crop can be tighter than the pinch limit. Panning must
    // preserve that selection, while a pinch cannot enlarge it further.
    const priorFraction = base.width / this.fullWidth(ratio, base.degrees);
    const minimum = Math.min(full * priorFraction, this.minimumWidth(full, ratio));
    const width = clamp(base.width / zoom, minimum, full);
    const anchor = this.geometry.sourcePoint(base, start.x, start.y);
    const request: CropState = { centerX: 0, centerY: 0, width: width, height: width / ratio, degrees: degrees };
    const offset = this.geometry.sourcePoint(request, finish.x, finish.y);
    request.centerX = anchor.x - offset.x;
    request.centerY = anchor.y - offset.y;
    this.frame = this.geometry.fit(request);
    this.dragFrame = undefined;
    if (elastic) {
      const limit = 38 * width / this.box.width;
      const displayWidth = width + resistance(base.width / zoom - width, width * 0.17);
      this.dragFrame = {
        centerX: this.frame.centerX + resistance(request.centerX - this.frame.centerX, limit),
        centerY: this.frame.centerY + resistance(request.centerY - this.frame.centerY, limit),
        width: displayWidth, height: displayWidth / ratio, degrees: degrees
      };
    }
  }

  doubleTap(point: CropPoint): void {
    if (!this.controls.doubleTapZoom) {
      return;
    }
    const f = this.frame;
    const ratio = f.width / f.height;
    const full = this.fullWidth(ratio, f.degrees);
    const minimum = this.minimumWidth(full, ratio);
    const zoom = f.width <= minimum + 1e-6 ? f.width / full : Math.pow(full / minimum, 1 / 5);
    const anchor = local(this.box, point);
    this.clearRotation();
    this.transform(f, anchor, anchor, zoom, 0, false);
  }

  private resize(t: TouchBase, point: CropPoint): void {
    const initial = t.box;
    const dx = point.x - t.first.x;
    const dy = point.y - t.first.y;
    const minWidth = Math.min(initial.width, Math.max(64, initial.width * 8 / t.base.width));
    const minHeight = Math.min(initial.height, Math.max(64, initial.height * 8 / t.base.height));
    let l = initial.left;
    let r = l + initial.width;
    let top = initial.top;
    let bottom = top + initial.height;
    if (t.edgeX < 0) {
      l = clamp(l + dx, 8, r - minWidth);
    } else if (t.edgeX > 0) {
      r = clamp(r + dx, l + minWidth, this.viewWidth - 8);
    }
    if (t.edgeY < 0) {
      top = clamp(top + dy, 8, bottom - minHeight);
    } else if (t.edgeY > 0) {
      bottom = clamp(bottom + dy, top + minHeight, this.viewHeight - 8);
    }
    const center = this.geometry.sourcePoint(t.base, ((l + r) / 2 - initial.left) / initial.width,
      ((top + bottom) / 2 - initial.top) / initial.height);
    this.frame = this.geometry.fit({ centerX: center.x, centerY: center.y,
      width: t.base.width * (r - l) / initial.width, height: t.base.height * (bottom - top) / initial.height,
      degrees: t.base.degrees });
    this.dragFrame = undefined;
    this.box = { left: l, top, width: r - l, height: bottom - top };
  }

  end(recenter: boolean = false): void {
    const resized = this.touch && (this.touch.edgeX !== 0 || this.touch.edgeY !== 0);
    this.touch = undefined;
    this.dragFrame = undefined;
    if (recenter || this.pendingCenter || (resized && this.controls.cropDragSmoothToCenter)) {
      this.pendingCenter = false;
      this.centerFrame();
    }
  }
}
