import { CropState } from './CropGeometry';

export enum CropFormat {
  JPEG = 'image/jpeg',
  PNG = 'image/png'
}

export interface CropOptions {
  sourceUri: string;
  maxWidth: number;
  maxHeight: number;
  quality: number;
  format: CropFormat;
  // -1 follows the upright image, 0 enables free resizing, >0 locks a ratio.
  ratio: number;
  circlePreview: boolean;
  circleOutput: boolean;
  outputDir?: string;
  scaleEnabled?: boolean;
  rotateEnabled?: boolean;
  doubleTapZoom?: boolean;
  maxScaleMultiplier?: number;
  freeStyleCropEnabled?: boolean;
  cropDragSmoothToCenter?: boolean;
  showCropGrid?: boolean;
  gridOnGestureOnly?: boolean;
  animationDuration?: number;
}

// Resolve defaults after all builder calls, so explicit overrides work in either order.
export class CropControls {
  readonly scaleEnabled: boolean;
  readonly rotateEnabled: boolean;
  readonly doubleTapZoom: boolean;
  readonly maxScaleMultiplier: number;
  readonly freeStyleCropEnabled: boolean;
  readonly cropDragSmoothToCenter: boolean;
  readonly showCropGrid: boolean;
  readonly gridOnGestureOnly: boolean;
  readonly animationDuration: number;

  constructor(options?: CropOptions) {
    const avatar = options?.circlePreview || options?.circleOutput || false;
    this.scaleEnabled = options?.scaleEnabled ?? true;
    this.rotateEnabled = options?.rotateEnabled ?? !avatar;
    this.doubleTapZoom = this.scaleEnabled && (options?.doubleTapZoom ?? true);
    this.maxScaleMultiplier = options?.maxScaleMultiplier ?? 10;
    this.freeStyleCropEnabled = !avatar && (options?.ratio ?? 0) <= 0 && (options?.freeStyleCropEnabled ?? true);
    this.cropDragSmoothToCenter = options?.cropDragSmoothToCenter ?? true;
    this.showCropGrid = options?.showCropGrid ?? true;
    this.gridOnGestureOnly = options?.gridOnGestureOnly ?? avatar;
    this.animationDuration = options?.animationDuration ?? 300;
  }
}

export interface CropResult {
  sourceUri: string;
  outputUri: string;
  outputPath: string;
  width: number;
  height: number;
  sizeBytes: number;
  format: CropFormat;
  circular: boolean;
  crop: CropState;
}

export enum CropItemStatus {
  CROPPED = 'cropped',
  SKIPPED = 'skipped',
  UNCHANGED = 'unchanged'
}

// The original position is the identity. Two positions may share the same URI.
export interface CropItemResult {
  index: number;
  sourceUri: string;
  outputUri: string;
  status: CropItemStatus;
  result?: CropResult;
}

export interface CropOutcome {
  items: CropItemResult[];
  cancelled: boolean;
  result?: CropResult;
}

export interface SourceInfo {
  width: number;
  height: number;
  orientation: number;
}

export interface ExportJob {
  source: SourceInfo;
  options: CropOptions;
  directory: string;
  frame: CropState;
}

export function exifOrientation(raw: string): number {
  const labels = ['top-left', 'top-right', 'bottom-right', 'bottom-left',
    'left-top', 'right-top', 'right-bottom', 'left-bottom'];
  const value = raw.trim().toLowerCase();
  const tag = labels.indexOf(value);
  if (tag >= 0) {
    return tag + 1;
  }
  const n = Number(value);
  return Number.isInteger(n) && n >= 1 && n <= 8 ? n : 1;
}

export function validateOptions(o: CropOptions): void {
  if (o.maxScaleMultiplier !== undefined && (!Number.isFinite(o.maxScaleMultiplier) || o.maxScaleMultiplier < 1)) {
    throw new Error('最大缩放倍数不能小于 1');
  }
  if (o.animationDuration !== undefined && (!Number.isSafeInteger(o.animationDuration) || o.animationDuration < 0)) {
    throw new Error('动画时长需为非负整数，单位为毫秒');
  }
  if (!o.sourceUri || o.sourceUri.trim().length === 0) {
    throw new Error('请选择一张图片');
  }
  if (!Number.isInteger(o.maxWidth) || !Number.isInteger(o.maxHeight) ||
    o.maxWidth < 1 || o.maxHeight < 1 || o.maxWidth > 8192 || o.maxHeight > 8192) {
    throw new Error('输出边长需在 1 到 8192 像素之间');
  }
  if (o.format !== CropFormat.JPEG && o.format !== CropFormat.PNG) {
    throw new Error('仅支持 JPEG 或 PNG 导出');
  }
  if (!Number.isInteger(o.quality) || o.quality < 0 || o.quality > 100) {
    throw new Error('图片质量需在 0 到 100 之间');
  }
  if (!Number.isFinite(o.ratio) || (o.ratio < 0 && o.ratio !== -1)) {
    throw new Error('无效的裁剪比例');
  }
  if ((o.circlePreview || o.circleOutput) && o.ratio !== 1) {
    throw new Error('圆形头像需要 1:1 裁剪比例');
  }
  if (o.circleOutput && o.format !== CropFormat.PNG) {
    throw new Error('透明圆形头像需使用 PNG 格式');
  }
  if (o.outputDir !== undefined && !o.outputDir.startsWith('/')) {
    throw new Error('输出目录必须是应用沙箱的绝对路径');
  }
}
