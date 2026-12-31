import { fileIo as fs, fileUri, hash } from '@kit.CoreFileKit';
import { CropController } from './CropController';
import { CropInteraction } from './core/CropInteraction';
import { CropGeometry, CropState } from './core/CropGeometry';
import { CropControls, CropOptions, CropItemResult, CropItemStatus, CropResult, ExportJob,
  SourceInfo, validateOptions } from './core/CropModel';
import { readSourceInfo } from './io/CropFiles';
import { runExport } from './io/ExportTask';

interface BatchSnapshot {
  options: CropOptions;
  skipped: boolean;
  source?: SourceInfo;
  frame?: CropState;
}

// A path, dimensions and even a timestamp can be identical after replacement.
// If a provider cannot be read by the file hashing API, never reuse its output.
async function sourceVersion(uri: string): Promise<string> {
  try {
    const path = uri.startsWith('file://') ? new fileUri.FileUri(uri).path : uri;
    // Never mistake an external provider's URI path for a local sandbox file.
    if (!path.startsWith('/') || (path !== uri && fileUri.getUriFromPath(path) !== uri)) {
      return '';
    }
    return await hash.hash(path, 'sha256');
  } catch (_) {
    return '';
  }
}

class BatchEntry {
  readonly options: CropOptions;
  readonly passthrough: boolean;
  skipped: boolean = false;
  draft?: CropInteraction;
  source?: SourceInfo;
  completed?: CropResult;
  signature: string = '';

  constructor(options: CropOptions, passthrough: boolean) {
    validateOptions(options);
    this.options = options;
    this.passthrough = passthrough;
  }

  snapshot(): BatchSnapshot {
    // Deep copy just the job inputs. Controllers, gestures and PixelMaps stay
    // live in the editor and are never passed into a batch export.
    const data: BatchSnapshot = { options: this.options, skipped: this.skipped,
      source: this.source, frame: this.draft?.frame };
    return JSON.parse(JSON.stringify(data)) as BatchSnapshot;
  }
}

async function discard(entry: BatchEntry): Promise<void> {
  const output = entry.completed;
  entry.completed = undefined;
  entry.signature = '';
  if (output) {
    try {
      await fs.unlink(output.outputPath);
    } catch (_) {
      console.warn('ArkCrop could not remove a pending batch file');
    }
  }
}

// No PixelMaps are stored in entries. Switching closes the old preview, while
// the source-space edit, rotation baseline and free crop box survive.
export class CropBatch {
  private entries: BatchEntry[] = [];
  readonly allowSkip: boolean;
  current: CropController;
  onSelectionChange?: () => void;
  index: number;
  failedIndex: number = -1;
  private busy: boolean = false;
  private disposed: boolean = false;
  private loading: Promise<void> = Promise.resolve();

  constructor(options: CropOptions[], allowSkip: boolean = true, passthrough: boolean[] = []) {
    this.allowSkip = allowSkip;
    for (let n = 0; n < options.length; n++) {
      this.entries.push(new BatchEntry(options[n], passthrough[n] === true));
    }
    this.index = this.entries.findIndex((item: BatchEntry) => !item.passthrough);
    if (this.index < 0) {
      throw new Error('请选择至少一张可裁剪的图片');
    }
    this.current = new CropController(this.entries[this.index].options);
  }

  get count(): number {
    return this.entries.length;
  }

  get sources(): string[] {
    return this.entries.map((item: BatchEntry) => item.options.sourceUri);
  }

  isSkipped(n: number): boolean {
    return this.entries[n].skipped;
  }

  isPassthrough(n: number): boolean {
    return this.entries[n].passthrough;
  }

  visited(n: number): boolean {
    return this.entries[n].draft !== undefined;
  }

  neighbor(direction: number): number {
    const step = direction < 0 ? -1 : 1;
    for (let n = this.index + step; n >= 0 && n < this.count; n += step) {
      if (!this.entries[n].passthrough) {
        return n;
      }
    }
    return -1;
  }

  canSelect(n: number): boolean {
    if (!Number.isInteger(n) || n < 0 || n >= this.count || this.entries[n].passthrough) {
      return false;
    }
    return this.allowSkip || this.entries.slice(0, n).every((e: BatchEntry) => e.passthrough || !!e.draft);
  }

  canFinish(): boolean {
    return this.allowSkip || this.entries.every((e: BatchEntry) => e.passthrough || !!e.draft);
  }

  private requireActive(): void {
    if (this.busy || this.disposed) {
      throw new Error('多图编辑已关闭或正在导出');
    }
  }

  select(n: number): CropController {
    this.requireActive();
    if (!this.canSelect(n)) {
      throw new Error('请按顺序裁剪可编辑的图片');
    }
    this.current.interaction?.end();
    this.current.release();
    this.index = n;
    this.current = new CropController(this.entries[n].options);
    this.onSelectionChange?.();
    return this.current;
  }

  async load(): Promise<void> {
    this.requireActive();
    const active = this.current;
    const entry = this.entries[this.index];
    // A rapid series of thumbnail taps should not start N decoders.
    const operation = this.loading.then(async () => {
      if (!this.disposed && this.current === active) {
        await active.load();
      }
    });
    this.loading = operation.catch(() => {});
    await operation;
    if (this.disposed || this.current !== active || !active.preview || !active.interaction) {
      return;
    }
    const info = active.preview.source;
    const previous = entry.source;
    if (previous && entry.draft && previous.width === info.width && previous.height === info.height &&
      previous.orientation === info.orientation) {
      active.interaction = entry.draft;
    } else {
      entry.draft = active.interaction;
    }
    entry.source = info;
    active.onDraw?.();
  }

  setSkipped(skip: boolean): void {
    this.requireActive();
    if (!this.allowSkip) {
      throw new Error('当前要求逐张裁剪');
    }
    this.entries[this.index].skipped = skip;
  }

  private async render(n: number, snapshot: BatchSnapshot, directory: string): Promise<CropItemResult> {
    const entry = this.entries[n];
    const o = snapshot.options;
    const uri = o.sourceUri;
    if (entry.passthrough || snapshot.skipped) {
      await discard(entry);
      return { index: n, sourceUri: uri, outputUri: uri,
        status: entry.passthrough ? CropItemStatus.UNCHANGED : CropItemStatus.SKIPPED };
    }
    const source = snapshot.source ?? await readSourceInfo(uri);
    const frame = snapshot.frame ?? new CropInteraction(
      new CropGeometry(source.width, source.height, source.orientation), o.ratio, new CropControls(o)).frame;
    const job: ExportJob = { source: source, options: o, frame: frame,
      directory: o.outputDir ?? directory };
    const version = await sourceVersion(uri);
    const signature = version ? version + ':' + JSON.stringify(job) : '';
    if (entry.completed && signature && signature === entry.signature) {
      try {
        if (!await fs.access(entry.completed.outputPath)) {
          entry.completed = undefined;
        }
      } catch (_) {
        entry.completed = undefined;
      }
    }
    if (!entry.completed || !signature || signature !== entry.signature) {
      await discard(entry);
      if (this.disposed) {
        throw new Error('已取消多图裁剪');
      }
      entry.completed = await runExport(job);
      entry.signature = signature;
    }
    const output = entry.completed;
    if (this.disposed) {
      await discard(entry);
      throw new Error('已取消多图裁剪');
    }
    return { index: n, sourceUri: uri, outputUri: output.outputUri, status: CropItemStatus.CROPPED, result: output };
  }

  async exportAll(directory: string, progress?: (position: number, total: number) => void): Promise<CropItemResult[]> {
    this.requireActive();
    if (!this.canFinish()) {
      throw new Error('请依次查看全部图片');
    }
    this.busy = true;
    this.failedIndex = -1;
    const results: CropItemResult[] = [];
    try {
      // Freeze every position before the first progress callback or await.
      const snapshots = this.entries.map((e: BatchEntry) => e.snapshot());
      for (let n = 0; n < this.count; n++) {
        if (this.disposed) {
          throw new Error('已取消多图裁剪');
        }
        progress?.(n + 1, this.count);
        try {
          results.push(await this.render(n, snapshots[n], directory));
        } catch (err) {
          this.failedIndex = n;
          throw new Error('第 ' + (n + 1) + ' 张导出失败。' + (err as Error).message);
        }
      }
      if (this.disposed) {
        throw new Error('已取消多图裁剪');
      }
      // Transfer ownership only after the entire batch has succeeded.
      this.entries.forEach((e: BatchEntry) => { e.completed = undefined; });
      return results;
    } finally {
      this.busy = false;
    }
  }

  release(): void {
    this.disposed = true;
    this.onSelectionChange = undefined;
    this.current.release();
    this.entries.forEach((e: BatchEntry) => {
      e.draft = undefined;
      discard(e);
    });
  }
}
