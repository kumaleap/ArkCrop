// Coordinates are local to the untransformed Swiper viewport, in vp.
export interface PreviewPoint {
  id: number;
  x: number;
  y: number;
}

export interface PreviewPose {
  scale: number;
  x: number;
  y: number;
}

export enum PreviewPhase {
  DOWN,
  MOVE,
  UP,
  CANCEL
}

function clamp(value: number, limit: number): number {
  return Math.min(limit, Math.max(-limit, value));
}

function distance(a: PreviewPoint, b: PreviewPoint): number {
  return Math.hypot(a.x - b.x, a.y - b.y);
}

export class PreviewZoom {
  pose: PreviewPose = { scale: 1, x: 0, y: 0 };
  // Once a pinch or zoomed pan starts, retain ownership until ALL fingers lift.
  ownsTouch: boolean = false;
  private paging: boolean = false;
  private width: number = 0;
  private height: number = 0;
  private ratio: number = 1;
  private first?: PreviewPoint;
  private second?: PreviewPoint;
  private start: PreviewPose = this.pose;
  private tap?: PreviewPoint;
  private tapTime: number = 0;
  private downTime: number = 0;
  private tapCandidate: boolean = false;

  layout(width: number, height: number, ratio: number): void {
    if (width > 0 && height > 0 && ratio > 0) {
      this.width = width;
      this.height = height;
      this.ratio = ratio;
      this.place(this.pose.scale, this.pose.x, this.pose.y);
    }
  }

  reset(): void {
    this.pose = { scale: 1, x: 0, y: 0 };
    this.tap = undefined;
    this.finish();
  }

  pageDrag(): void {
    if (!this.ownsTouch) {
      this.paging = true;
      this.tap = undefined;
      this.tapCandidate = false;
    }
  }

  private finish(): void {
    this.first = undefined;
    this.second = undefined;
    this.ownsTouch = false;
    this.paging = false;
    this.tapCandidate = false;
  }

  private place(scale: number, x: number, y: number): void {
    // Clamp to the fitted picture, excluding the letterbox around a portrait or landscape.
    const w = Math.min(this.width, this.height * this.ratio);
    const h = Math.min(this.height, this.width / this.ratio);
    this.pose = { scale: scale, x: clamp(x, Math.max(0, (w * scale - this.width) / 2)),
      y: clamp(y, Math.max(0, (h * scale - this.height) / 2)) };
  }

  private toggle(p: PreviewPoint): void {
    if (this.pose.scale > 1) {
      this.reset();
      return;
    }
    const scale = 2.5;
    this.place(scale, (this.width / 2 - p.x) * (scale - 1), (this.height / 2 - p.y) * (scale - 1));
  }

  private lift(time: number): boolean {
    let animate = false;
    const p = this.first;
    if (p && this.tapCandidate && time - this.downTime <= 250) {
      if (this.tap && time - this.tapTime <= 320 && distance(p, this.tap) <= 32) {
        this.tap = undefined;
        this.toggle(p);
        animate = true;
      } else {
        this.tap = p;
        this.tapTime = time;
      }
    } else {
      this.tap = undefined;
    }
    if (this.pose.scale > 1 && this.pose.scale < 1.03) {
      this.reset();
      animate = true;
    }
    this.finish();
    return animate;
  }

  // Returns true only for discrete, animated changes. Pinch and drag follow fingers directly.
  update(phase: PreviewPhase, points: PreviewPoint[], time: number): boolean {
    if (phase === PreviewPhase.CANCEL) {
      this.tap = undefined;
      this.finish();
      return false;
    }
    if (points.length === 0) {
      return this.lift(time);
    }
    const a = points[0];
    const b = points.length > 1 ? points[1] : undefined;
    if (phase === PreviewPhase.DOWN && !b) {
      this.paging = false;
      this.ownsTouch = this.pose.scale > 1;
      this.downTime = time;
      this.tapCandidate = true;
    }
    if (this.paging) {
      return false;
    }
    if (b || phase === PreviewPhase.UP) {
      this.ownsTouch = true;
      this.tapCandidate = false;
      this.tap = undefined;
    }
    const p = this.first;
    const q = this.second;
    if (phase !== PreviewPhase.MOVE || !p || p.id !== a.id || q?.id !== b?.id) {
      this.first = a;
      this.second = b;
      this.start = this.pose;
      return false;
    }
    if (b && q) {
      const scale = Math.max(1, Math.min(5, this.start.scale * distance(a, b) / Math.max(1, distance(p, q))));
      const factor = scale / this.start.scale;
      const anchorX = (p.x + q.x - this.width) / 2 - this.start.x;
      const anchorY = (p.y + q.y - this.height) / 2 - this.start.y;
      this.place(scale, (a.x + b.x - this.width) / 2 - anchorX * factor,
        (a.y + b.y - this.height) / 2 - anchorY * factor);
    } else {
      if (distance(p, a) > 8) {
        this.tap = undefined;
        this.tapCandidate = false;
      }
      if (this.ownsTouch && this.start.scale > 1) {
        this.place(this.start.scale, this.start.x + a.x - p.x, this.start.y + a.y - p.y);
      }
    }
    return false;
  }
}
