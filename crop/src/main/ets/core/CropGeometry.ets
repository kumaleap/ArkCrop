// All coordinates are continuous pixel edges, not pixel indices. Positive angles
// rotate the image clockwise on a screen whose y axis points down.
export interface CropPoint {
  x: number;
  y: number;
}

export interface CropSize {
  width: number;
  height: number;
}

export interface CropState {
  centerX: number;
  centerY: number;
  width: number;
  height: number;
  degrees: number;
}

function positive(value: number): boolean {
  return Number.isFinite(value) && value > 0;
}

function dimension(value: number): boolean {
  return Number.isSafeInteger(value) && value > 0;
}

function clampCenter(value: number, extent: number, edge: number): number {
  return Math.max(extent, Math.min(value, edge - extent));
}

function trig(degrees: number): CropPoint {
  const radians = (degrees % 360) * Math.PI / 180;
  const c = Math.cos(radians);
  const s = Math.sin(radians);
  return { x: Math.abs(c) < 1e-14 ? 0 : c, y: Math.abs(s) < 1e-14 ? 0 : s };
}

// One instance describes a raw image and the orientation still to apply.
// If a decoder already normalized it, use orientation 1 and the normalized size.
export class CropGeometry {
  readonly rawWidth: number;
  readonly rawHeight: number;
  readonly width: number;
  readonly height: number;
  readonly orientation: number;

  constructor(rawWidth: number, rawHeight: number, orientation: number = 1) {
    if (!dimension(rawWidth) || !dimension(rawHeight) ||
      !Number.isInteger(orientation) || orientation < 1 || orientation > 8) {
      throw new Error('Invalid source size or EXIF orientation');
    }
    this.rawWidth = rawWidth;
    this.rawHeight = rawHeight;
    this.orientation = orientation;
    this.width = orientation >= 5 ? rawHeight : rawWidth;
    this.height = orientation >= 5 ? rawWidth : rawHeight;
  }

  initial(ratio: number): CropState {
    if (!positive(ratio)) {
      throw new Error('Invalid crop aspect ratio');
    }
    const width = Math.min(this.width, this.height * ratio);
    return this.fit({ centerX: this.width / 2, centerY: this.height / 2,
      width: width, height: width / ratio, degrees: 0 });
  }

  // Clamp by projecting all four crop corners onto both upright source axes.
  fit(request: CropState): CropState {
    if (!positive(request.width) || !positive(request.height) ||
      !Number.isFinite(request.degrees) || !Number.isFinite(request.centerX) ||
      !Number.isFinite(request.centerY)) {
      throw new Error('Invalid crop state');
    }
    const axis = trig(request.degrees);
    const c = Math.abs(axis.x);
    const s = Math.abs(axis.y);
    const spanX = c * request.width + s * request.height;
    const spanY = s * request.width + c * request.height;
    const k = Math.min(1, this.width / spanX, this.height / spanY);
    if (request.width * k < 1 - 1e-9 || request.height * k < 1 - 1e-9) {
      throw new Error('Crop smaller than a source pixel');
    }
    return {
      centerX: clampCenter(request.centerX, spanX * k / 2, this.width),
      centerY: clampCenter(request.centerY, spanY * k / 2, this.height),
      width: request.width * k, height: request.height * k,
      degrees: request.degrees % 360
    };
  }

  // Inverse map from normalized frame coordinates to upright source pixels.
  sourcePoint(state: CropState, u: number, v: number): CropPoint {
    const axis = trig(state.degrees);
    const x = (u - 0.5) * state.width;
    const y = (v - 0.5) * state.height;
    return { x: state.centerX + axis.x * x + axis.y * y,
      y: state.centerY - axis.y * x + axis.x * y };
  }

  // Start and end are normalized gesture centers in the crop frame.
  // Use the state captured at gesture start with cumulative zoom and rotation.
  gesture(base: CropState, start: CropPoint, end: CropPoint, zoom: number, turn: number): CropState {
    if (!positive(zoom) || !Number.isFinite(turn)) {
      throw new Error('Invalid gesture');
    }
    const anchor = this.sourcePoint(base, start.x, start.y);
    const next = this.fit({ centerX: base.centerX, centerY: base.centerY,
      width: base.width / zoom, height: base.height / zoom, degrees: base.degrees + turn });
    const current = this.sourcePoint(next, end.x, end.y);
    next.centerX += anchor.x - current.x;
    next.centerY += anchor.y - current.y;
    return this.fit(next);
  }

  outputSize(state: CropState, maxWidth: number, maxHeight: number): CropSize {
    if (!dimension(maxWidth) || !dimension(maxHeight)) {
      throw new Error('Invalid output limits');
    }
    const bounded = this.fit(state);
    const k = Math.min(1, maxWidth / bounded.width, maxHeight / bounded.height);
    return { width: Math.max(1, Math.round(bounded.width * k)),
      height: Math.max(1, Math.round(bounded.height * k)) };
  }

  // Raw full-frame PixelMap -> upright source. Translation uses image edges.
  private orient(): number[] {
    const w = this.rawWidth;
    const h = this.rawHeight;
    switch (this.orientation) {
      case 2: return [-1, 0, w, 0, 1, 0];
      case 3: return [-1, 0, w, 0, -1, h];
      case 4: return [1, 0, 0, 0, -1, h];
      case 5: return [0, 1, 0, 1, 0, 0];
      case 6: return [0, -1, h, 1, 0, 0];
      case 7: return [0, -1, h, -1, 0, w];
      case 8: return [0, 1, 0, -1, 0, w];
      default: return [1, 0, 0, 0, 1, 0];
    }
  }

  // Full-field decode at any resolution -> preview or export, in row-major order.
  matrix(state: CropState, decoded: CropSize, target: CropSize): number[] {
    return this.previewMatrix(this.fit(state), decoded, target);
  }

  // During a drag only, the display can extend beyond the committed source bounds.
  previewMatrix(frame: CropState, decoded: CropSize, target: CropSize): number[] {
    if (!dimension(decoded.width) || !dimension(decoded.height) ||
      !dimension(target.width) || !dimension(target.height)) {
      throw new Error('Invalid raster dimensions');
    }
    const axis = trig(frame.degrees);
    const c = axis.x;
    const s = axis.y;
    const a = this.orient();
    const dx = a[2] - frame.centerX;
    const dy = a[5] - frame.centerY;
    const sx = this.rawWidth / decoded.width;
    const sy = this.rawHeight / decoded.height;
    const kx = target.width / frame.width;
    const ky = target.height / frame.height;
    return [
      kx * (c * a[0] - s * a[3]) * sx,
      kx * (c * a[1] - s * a[4]) * sy,
      target.width / 2 + kx * (c * dx - s * dy),
      ky * (s * a[0] + c * a[3]) * sx,
      ky * (s * a[1] + c * a[4]) * sy,
      target.height / 2 + ky * (s * dx + c * dy),
      0, 0, 1
    ];
  }
}
