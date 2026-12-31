import { CropPoint, CropState } from './CropGeometry';
export interface CropBox {
  left: number;
  top: number;
  width: number;
  height: number;
}

export interface CropPose {
  frame: CropState;
  box: CropBox;
}

// A stroke counts as a tap only if it stayed short, stationary and single-fingered.
export class CropTaps {
  private downPoint?: CropPoint;
  private downTime: number = 0;
  private previous?: CropPoint;
  private previousTime: number = 0;

  cancel(): void {
    this.downPoint = undefined;
    this.previous = undefined;
  }

  down(point: CropPoint, time: number): void {
    this.downPoint = point;
    this.downTime = time;
  }

  move(point: CropPoint): void {
    if (this.downPoint && Math.hypot(point.x - this.downPoint.x, point.y - this.downPoint.y) > 9) {
      this.cancel();
    }
  }

  up(time: number): CropPoint | undefined {
    const p = this.downPoint;
    this.downPoint = undefined;
    if (!p || time - this.downTime > 240) {
      this.cancel();
      return undefined;
    }
    if (this.previous && time >= this.previousTime && time - this.previousTime <= 320 &&
      Math.hypot(p.x - this.previous.x, p.y - this.previous.y) < 32) {
      this.previous = undefined;
      return p;
    }
    this.previous = p;
    this.previousTime = time;
    return undefined;
  }
}

function mix(a: number, b: number, t: number): number {
  return a + (b - a) * t;
}

export function shorterAngle(delta: number): number {
  return ((delta % 360 + 540) % 360) - 180;
}

export function samePose(a: CropPose, b: CropPose): boolean {
  const f = a.frame;
  const g = b.frame;
  return Math.abs(f.centerX - g.centerX) < 1e-6 && Math.abs(f.centerY - g.centerY) < 1e-6 &&
    Math.abs(f.width - g.width) < 1e-6 && Math.abs(f.height - g.height) < 1e-6 &&
    Math.abs(shorterAngle(f.degrees - g.degrees)) < 1e-6 &&
    Math.abs(a.box.left - b.box.left) < 0.01 && Math.abs(a.box.top - b.box.top) < 0.01 &&
    Math.abs(a.box.width - b.box.width) < 0.01 && Math.abs(a.box.height - b.box.height) < 0.01;
}

// Interpolate a single source-pixels-per-vp scale. Interpolating each image
// axis separately would stretch the image as the crop changes aspect ratio.
export function tweenPose(a: CropPose, b: CropPose, elapsed: number): CropPose {
  if (elapsed <= 0) {
    return a;
  }
  if (elapsed >= 1) {
    return b;
  }
  const t = 1 - Math.pow(1 - elapsed, 3);
  const box: CropBox = {
    left: mix(a.box.left, b.box.left, t), top: mix(a.box.top, b.box.top, t),
    width: mix(a.box.width, b.box.width, t), height: mix(a.box.height, b.box.height, t)
  };
  const f = a.frame;
  const g = b.frame;
  const sameAspect = Math.abs(f.width / f.height - g.width / g.height) < 1e-7;
  const scale = sameAspect ? mix(f.width, g.width, t) / box.width :
    mix(f.width / a.box.width, g.width / b.box.width, t);
  const frame: CropState = {
    centerX: mix(f.centerX, g.centerX, t), centerY: mix(f.centerY, g.centerY, t),
    width: box.width * scale, height: box.height * scale,
    degrees: f.degrees + shorterAngle(g.degrees - f.degrees) * t
  };
  return { frame: frame, box: box };
}
