import { fileIo as fs } from '@kit.CoreFileKit';
import { CropGeometry, CropSize } from './core/CropGeometry';
import { CropInteraction } from './core/CropInteraction';
import { planExport } from './core/CropPlan';
import { CropControls, CropOptions, CropResult, ExportJob, validateOptions } from './core/CropModel';
import { loadPreview, Preview } from './io/CropFiles';
import { runExport } from './io/ExportTask';

export class CropController {
  readonly options: CropOptions;
  readonly controls: CropControls;
  preview?: Preview;
  interaction?: CropInteraction;
  onDraw?: (animate?: boolean, adjusting?: boolean) => void;
  private loading: boolean = false;
  private exporting: boolean = false;
  private disposed: boolean = false;

  constructor(options: CropOptions) {
    validateOptions(options);
    this.options = options;
    this.controls = new CropControls(options);
  }

  async load(): Promise<void> {
    if (this.disposed || this.loading || this.preview) {
      throw new Error('请为每次裁剪创建独立控制器');
    }
    this.loading = true;
    try {
      const preview = await loadPreview(this.options.sourceUri);
      if (this.disposed) {
        await preview.pixels.release();
        return;
      }
      this.preview = preview;
      const info = preview.source;
      const g = new CropGeometry(info.width, info.height, info.orientation);
      this.interaction = new CropInteraction(g, this.options.ratio, this.controls);
      this.onDraw?.();
    } finally {
      this.loading = false;
    }
  }

  outputSize(): CropSize {
    const i = this.interaction;
    if (!i) {
      return { width: 0, height: 0 };
    }
    return planExport(i.geometry, i.frame, this.options.maxWidth, this.options.maxHeight).size;
  }

  reset(): void {
    this.interaction?.reset();
    this.onDraw?.(true);
  }

  rotate90(): void {
    this.interaction?.quarterTurn();
    this.onDraw?.(true);
  }

  rotateTo(degrees: number, finished: boolean = true): void {
    this.interaction?.rotateTo(degrees, finished);
    this.onDraw?.(false, !finished);
  }

  setRatio(ratio: number): void {
    if (this.options.circlePreview || this.options.circleOutput || this.options.ratio > 0) {
      throw new Error('当前模式已锁定比例');
    }
    if (ratio === 0 && !this.controls.freeStyleCropEnabled) {
      throw new Error('当前已禁用自由裁剪');
    }
    this.interaction?.selectRatio(ratio);
    this.onDraw?.(true);
  }

  async exportImage(defaultDirectory: string): Promise<CropResult> {
    if (this.disposed || !this.interaction || !this.preview || this.exporting) {
      throw new Error('图片尚未就绪或已在导出');
    }
    this.exporting = true;
    try {
      const job: ExportJob = { source: this.preview.source, options: this.options,
        frame: this.interaction.frame, directory: this.options.outputDir ?? defaultDirectory };
      const result = await runExport(job);
      if (this.disposed) {
        try {
          await fs.unlink(result.outputPath);
        } catch (_) {
          console.warn('ArkCrop could not remove its cancelled output');
        }
        throw new Error('编辑器已关闭');
      }
      return result;
    } finally {
      this.exporting = false;
    }
  }

  release(): void {
    this.disposed = true;
    this.onDraw = undefined;
    const pixels = this.preview?.pixels;
    this.preview = undefined;
    this.interaction = undefined;
    if (pixels) {
      pixels.release().catch(() => console.warn('ArkCrop preview already released'));
    }
  }
}
