import { CropBatch } from './CropBatch';
import { CropController } from './CropController';
import { CropFormat, CropOptions, CropOutcome, CropResult, CropItemResult, CropItemStatus } from './core/CropModel';

// One host belongs to one page. Bind it to @State and show CropEditor while active.
export class CropHost {
  current?: CropController = undefined;
  busy: boolean = false;
  batch?: CropBatch = undefined;
  private finish?: (outcome: CropOutcome) => void;

  open(controller: CropController, batch?: CropBatch): Promise<CropOutcome> {
    if (this.current) {
      return Promise.reject(new Error('该页面已经打开裁剪器'));
    }
    return new Promise<CropOutcome>((resolve) => {
      this.finish = resolve;
      this.batch = batch;
      this.current = controller;
    });
  }

  complete(result?: CropResult, items?: CropItemResult[]): void {
    const done = this.finish;
    this.finish = undefined;
    this.busy = false;
    if (this.batch) {
      this.batch.release();
      this.batch = undefined;
    } else {
      this.current?.release();
    }
    this.current = undefined;
    if (done) {
      const outputs: CropItemResult[] = items ?? [];
      if (result) {
        outputs.push({ index: 0, sourceUri: result.sourceUri, outputUri: result.outputUri,
          status: CropItemStatus.CROPPED, result: result });
      }
      done({ cancelled: !result && !items, result: result, items: outputs });
    }
  }

  cancel(): boolean {
    if (!this.current) {
      return false;
    }
    if (!this.busy || this.batch) {
      this.complete();
    }
    return true;
  }
}

export class ArkCrop {
  private options: CropOptions;
  private sources?: string[];
  private allowSkip: boolean = true;
  private ratios: Map<number, number> = new Map();
  private mimeTypes: Map<number, string> = new Map();
  private skipTypes: string[] = [];

  private constructor(uri: string) {
    this.options = {
      sourceUri: uri, maxWidth: 4096, maxHeight: 4096, quality: 94,
      ratio: 0, circlePreview: false, circleOutput: false, format: CropFormat.JPEG
    };
  }

  static of(uri: string): ArkCrop {
    return new ArkCrop(uri);
  }

  static ofMany(uris: string[]): ArkCrop {
    if (uris.length === 0) {
      throw new Error('多图裁剪至少需要一张图片');
    }
    const builder = new ArkCrop(uris[0]);
    builder.sources = uris.slice();
    return builder;
  }

  withAllowSkip(value: boolean): ArkCrop {
    this.allowSkip = value;
    return this;
  }

  private checkIndex(index: number): void {
    if (!this.sources || !Number.isInteger(index) || index < 0 || index >= this.sources.length) {
      throw new Error('请使用多图列表中的有效下标');
    }
  }

  withItemAspectRatio(index: number, x: number, y: number): ArkCrop {
    this.checkIndex(index);
    this.ratios.set(index, this.aspectRatio(x, y));
    return this;
  }

  withItemMimeType(index: number, mime: string): ArkCrop {
    this.checkIndex(index);
    this.mimeTypes.set(index, mime.trim().toLowerCase());
    return this;
  }

  withSkipCropMimeTypes(types: string[]): ArkCrop {
    this.skipTypes = types.map((mime: string) => mime.trim().toLowerCase());
    return this;
  }

  private passthrough(index: number, uri: string): boolean {
    const path = uri.split('?')[0].split('#')[0].toLowerCase();
    let mime = this.mimeTypes.get(index);
    if (!mime) {
      if (/\.(mp4|mov|m4v|mkv|avi|webm|3gp|mp3|aac|wav|m4a|flac)$/.test(path)) {
        return true;
      }
      const ext = path.slice(path.lastIndexOf('.') + 1);
      mime = 'image/' + (ext === 'jpg' ? 'jpeg' : (ext === 'svg' ? 'svg+xml' : ext));
    }
    return mime.startsWith('video/') || mime.startsWith('audio/') || this.skipTypes.includes(mime);
  }

  withScaleEnabled(value: boolean): ArkCrop {
    this.options.scaleEnabled = value;
    return this;
  }

  withRotateEnabled(value: boolean): ArkCrop {
    this.options.rotateEnabled = value;
    return this;
  }

  withDoubleTapZoom(value: boolean): ArkCrop {
    this.options.doubleTapZoom = value;
    return this;
  }

  withMaxScaleMultiplier(value: number): ArkCrop {
    this.options.maxScaleMultiplier = value;
    return this;
  }

  withFreeStyleCropEnabled(value: boolean): ArkCrop {
    this.options.freeStyleCropEnabled = value;
    return this;
  }

  withCropDragSmoothToCenter(value: boolean): ArkCrop {
    this.options.cropDragSmoothToCenter = value;
    return this;
  }

  withShowCropGrid(value: boolean, onlyOnGesture: boolean = false): ArkCrop {
    this.options.showCropGrid = value;
    this.options.gridOnGestureOnly = onlyOnGesture;
    return this;
  }

  withAnimationDuration(value: number): ArkCrop {
    this.options.animationDuration = value;
    return this;
  }

  private aspectRatio(x: number, y: number): number {
    if (!Number.isFinite(x) || !Number.isFinite(y) || x <= 0 || y <= 0) {
      throw new Error('请使用正数指定裁剪比例');
    }
    const ratio = x / y;
    if (!Number.isFinite(ratio) || ratio <= 0) {
      throw new Error('裁剪比例超出有效范围');
    }
    return ratio;
  }

  withAspectRatio(x: number, y: number): ArkCrop {
    this.options.ratio = this.aspectRatio(x, y);
    return this;
  }

  withMaxResultSize(width: number, height: number): ArkCrop {
    this.options.maxWidth = width;
    this.options.maxHeight = height;
    return this;
  }

  withFormat(format: CropFormat, quality: number = 94): ArkCrop {
    this.options.format = format;
    this.options.quality = quality;
    return this;
  }

  withOutputDir(directory: string): ArkCrop {
    this.options.outputDir = directory;
    return this;
  }

  withCirclePreview(enabled: boolean = true): ArkCrop {
    this.options.circlePreview = enabled;
    if (enabled) {
      this.options.ratio = 1;
    }
    return this;
  }

  withCircleOutput(enabled: boolean = true): ArkCrop {
    this.options.circleOutput = enabled;
    if (enabled) {
      this.withCirclePreview().withFormat(CropFormat.PNG);
    }
    return this;
  }

  private snapshot(uri: string, index: number): CropOptions {
    const o = this.options;
    return {
      sourceUri: uri, maxWidth: o.maxWidth, maxHeight: o.maxHeight,
      quality: o.quality, ratio: this.ratios.get(index) ?? o.ratio, format: o.format, circlePreview: o.circlePreview,
      circleOutput: o.circleOutput, outputDir: o.outputDir,
      scaleEnabled: o.scaleEnabled, rotateEnabled: o.rotateEnabled, doubleTapZoom: o.doubleTapZoom,
      maxScaleMultiplier: o.maxScaleMultiplier, freeStyleCropEnabled: o.freeStyleCropEnabled,
      cropDragSmoothToCenter: o.cropDragSmoothToCenter, animationDuration: o.animationDuration,
      showCropGrid: o.showCropGrid, gridOnGestureOnly: o.gridOnGestureOnly
    };
  }

  build(): CropController {
    if (this.sources) {
      throw new Error('多图请求请使用 buildBatch()');
    }
    return new CropController(this.snapshot(this.options.sourceUri, 0));
  }

  buildBatch(): CropBatch {
    const sources = this.sources;
    if (!sources) {
      throw new Error('请使用 ArkCrop.ofMany() 创建多图请求');
    }
    return new CropBatch(sources.map((uri: string, i: number) => this.snapshot(uri, i)), this.allowSkip,
      sources.map((uri: string, i: number) => this.passthrough(i, uri)));
  }

  async start(host: CropHost): Promise<CropOutcome> {
    if (this.sources) {
      const batch = this.buildBatch();
      return host.open(batch.current, batch);
    }
    return host.open(this.build());
  }
}
