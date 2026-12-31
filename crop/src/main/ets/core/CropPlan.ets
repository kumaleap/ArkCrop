import { CropGeometry, CropSize, CropState } from './CropGeometry';

export interface DecodePlan {
  x: number;
  y: number;
  width: number;
  height: number;
  region: boolean;
}

export interface ExportPlan {
  size: CropSize;
  decode: DecodePlan;
}

export function fittedSize(width: number, height: number, edge: number): CropSize {
  const scale = Math.min(1, edge / Math.max(width, height));
  return { width: Math.max(1, Math.round(width * scale)), height: Math.max(1, Math.round(height * scale)) };
}

// If downsampling the entire field would lose detail, decode just the source
// bounds of the rotated crop. Never mix desiredRegion and desiredSize.
function tryDecode(g: CropGeometry, frame: CropState, output: CropSize): DecodePlan | undefined {
  const w = g.rawWidth;
  const h = g.rawHeight;
  const budget = 20 * 1024 * 1024;
  if (output.width * output.height > 16 * 1024 * 1024) {
    return undefined;
  }
  // A one-pixel short edge is rounded up. It must not force a full-resolution
  // decode of a panorama when only the long edge still needs downsampling.
  const scale = Math.min(1, output.width === 1 || output.height === 1 ?
    Math.max(output.width, output.height) / Math.max(frame.width, frame.height) :
    Math.max(output.width / frame.width, output.height / frame.height));
  const dw = Math.max(1, Math.ceil(w * scale));
  const dh = Math.max(1, Math.ceil(h * scale));
  if (dw * dh <= budget && Math.max(dw, dh) <= 10000) {
    return { x: 0, y: 0, width: dw, height: dh, region: false };
  }
  const m = g.matrix(frame, { width: w, height: h }, output);
  const det = m[0] * m[4] - m[1] * m[3];
  let left = w;
  let top = h;
  let right = 0;
  let bottom = 0;
  for (let i = 0; i < 4; i++) {
    const x = (i % 2) * output.width - m[2];
    const y = Math.floor(i / 2) * output.height - m[5];
    const sx = (m[4] * x - m[1] * y) / det;
    const sy = (m[0] * y - m[3] * x) / det;
    left = Math.min(left, sx);
    top = Math.min(top, sy);
    right = Math.max(right, sx);
    bottom = Math.max(bottom, sy);
  }
  const x0 = Math.max(0, Math.floor(left) - 2);
  const y0 = Math.max(0, Math.floor(top) - 2);
  const rw = Math.min(w, Math.ceil(right) + 2) - x0;
  const rh = Math.min(h, Math.ceil(bottom) + 2) - y0;
  if (rw * rh > budget || Math.max(rw, rh) > 10000) {
    return undefined;
  }
  return { x: x0, y: y0, width: rw, height: rh, region: true };
}

export function planDecode(g: CropGeometry, frame: CropState, output: CropSize): DecodePlan {
  const plan = tryDecode(g, frame, output);
  if (!plan) {
    throw new Error('图片较大，请减小输出尺寸或缩小裁剪区域');
  }
  return plan;
}

// Keep an exact region decode whenever possible. Otherwise find the largest
// integer long edge that fits both budgets, including decoder rounding.
export function planExport(g: CropGeometry, frame: CropState, maxWidth: number, maxHeight: number): ExportPlan {
  const requested = g.outputSize(frame, maxWidth, maxHeight);
  const direct = tryDecode(g, frame, requested);
  if (direct) {
    return { size: requested, decode: direct };
  }
  let lower = 1;
  let upper = Math.max(requested.width, requested.height) - 1;
  while (lower < upper) {
    const edge = Math.ceil((lower + upper) / 2);
    const size = g.outputSize(frame, Math.min(maxWidth, edge), Math.min(maxHeight, edge));
    if (tryDecode(g, frame, size)) {
      lower = edge;
    } else {
      upper = edge - 1;
    }
  }
  const actual = g.outputSize(frame, Math.min(maxWidth, lower), Math.min(maxHeight, lower));
  return { size: actual, decode: planDecode(g, frame, actual) };
}

export function renderMatrix(g: CropGeometry, frame: CropState, output: CropSize, plan: DecodePlan,
  actual: CropSize): number[] {
  if (!plan.region) {
    return g.matrix(frame, actual, output);
  }
  if (actual.width !== plan.width || actual.height !== plan.height) {
    throw new Error('此图片不支持精确区域解码，请减小输出尺寸');
  }
  const m = g.matrix(frame, { width: g.rawWidth, height: g.rawHeight }, output);
  m[2] += m[0] * plan.x + m[1] * plan.y;
  m[5] += m[3] * plan.x + m[4] * plan.y;
  return m;
}
