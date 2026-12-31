import { PreviewZoom, PreviewPoint, PreviewPhase } from './PreviewZoom';
import { UIContext } from '@kit.ArkUI';
import { fileIo as fs, fileUri } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { util } from '@kit.ArkTS';
import { ArkCrop, CropHost, CropItemResult, CropItemStatus, CropBatch } from '@ark/crop';

async function ready(host: CropHost, index: number): Promise<void> {
  for (let attempt = 0; attempt < 80; attempt++) {
    await new Promise<void>((resolve) => setTimeout(resolve, 40));
    if (host.current?.onDraw && host.batch?.index === index && (host.current?.interaction?.box.width ?? 0) > 1) {
      return;
    }
  }
  throw new Error('多图切换后未完成布局，第 ' + (index + 1) + ' 张');
}

async function verifyItem(item: CropItemResult, index: number, width: number, height: number): Promise<void> {
  const result = item.result;
  if (item.index !== index || item.status !== CropItemStatus.CROPPED || !result ||
    result.width !== width || result.height !== height || result.outputUri !== item.outputUri) {
    throw new Error('多图输出信息异常，第 ' + (index + 1) + ' 张');
  }
  const source = image.createImageSource(result.outputPath);
  try {
    const info = await source.getImageInfo();
    if (info.size.width !== width || info.size.height !== height) {
      throw new Error('多图文件实际尺寸异常');
    }
  } finally {
    await source.release();
  }
}

type CheckResults = (items: CropItemResult[]) => Promise<void>;

// Sample only the demo preview viewport, never the phone screen. The first two
// pictures are both square, so a size-only check would miss stale content.
async function previewPixels(ui: UIContext): Promise<Uint8Array> {
  const id = 'arkcrop-result-preview';
  let pixels: image.PixelMap | undefined;
  try {
    pixels = await ui.getComponentSnapshot().get(id, { scale: 0.125, waitUntilRenderFinished: true });
    const buffer = new ArrayBuffer(pixels.getPixelBytesNumber());
    await pixels.readPixelsToBuffer(buffer);
    return new Uint8Array(buffer);
  } catch (err) {
    throw new Error('读取示例图预览失败，' + (err as Error).message);
  } finally {
    await pixels?.release();
  }
}

function pixelDifference(a: Uint8Array, b: Uint8Array): number {
  if (!a.length || a.length !== b.length) {
    return 255;
  }
  let total = 0;
  for (let i = 0; i < a.length; i++) {
    total += Math.abs(a[i] - b[i]);
  }
  return total / a.length;
}

function highlightVisible(ui: UIContext, index: number): boolean {
  const highlight = ui.getFrameNodeById('arkcrop-selected-' + index);
  const strip = ui.getFrameNodeById('arkcrop-result-strip');
  if (!highlight || !strip) {
    return false;
  }
  const left = highlight.getPositionToWindow().x - strip.getPositionToWindow().x;
  const width = ui.px2vp(highlight.getMeasuredSize().width);
  return width > 0 && left >= -1 && left + width <= ui.px2vp(strip.getMeasuredSize().width) + 1;
}

export async function checkPreviewSwitching(ui: UIContext, items: CropItemResult[], pager: SwiperController,
  select: (index: number) => void, selected: () => number): Promise<void> {
  let initial: Uint8Array | undefined;
  let previous: Uint8Array | undefined;
  let lastIndex = 0;
  // Non-adjacent jumps use the thumbnail handler. Adjacent moves use native
  // page changes, including both boundaries, without directly setting state.
  for (const index of [0, 0, 2, 1, 3, 4, 5, 5, 0]) {
    if (previous) {
      if (index === lastIndex + 1 || (index === lastIndex && index === items.length - 1)) {
        pager.showNext();
      } else if (index === lastIndex - 1 || (index === 0 && lastIndex === 0)) {
        pager.showPrevious();
      } else {
        select(index);
      }
    }
    await new Promise<void>((resolve) => setTimeout(resolve, 350));
    for (let attempt = 0; attempt < 15 && (selected() !== index || !highlightVisible(ui, index)); attempt++) {
      await new Promise<void>((resolve) => setTimeout(resolve, 60));
    }
    if (selected() !== index || !highlightVisible(ui, index)) {
      throw new Error('大图与缩略图未同步，预期第 ' + (index + 1) + ' 张，实际第 ' + (selected() + 1) + ' 张');
    }
    const current = await previewPixels(ui);
    if ((previous && (index === lastIndex ? pixelDifference(previous, current) > 2 :
      pixelDifference(previous, current) < 5)) || (index === 0 && initial && pixelDifference(initial, current) > 2)) {
      throw new Error('结果页切换后预览画面不符，第 ' + (index + 1) + ' 张');
    }
    if (!initial) {
      initial = current;
    }
    previous = current;
    lastIndex = index;
  }
}

type PreviewInput = (phase: PreviewPhase, points: PreviewPoint[]) => void;

function tapTwice(input: PreviewInput, p: PreviewPoint): void {
  for (let i = 0; i < 2; i++) {
    input(PreviewPhase.DOWN, [p]);
    input(PreviewPhase.UP, []);
  }
}

// Feed local coordinates through the same handler as the preview. Validate
// rendered changes on the built-in image, as well as the gesture handoff.
export async function checkPreviewZoom(ui: UIContext, zoom: PreviewZoom, input: PreviewInput,
  select: (index: number) => void, selected: () => number): Promise<void> {
  const node = ui.getFrameNodeById('arkcrop-result-preview');
  if (!node) {
    throw new Error('未找到预览组件');
  }
  const edge = ui.px2vp(node.getMeasuredSize().width);
  const center: PreviewPoint = { id: 1, x: edge * 0.5, y: edge * 0.5 };
  const left: PreviewPoint = { id: 1, x: edge * 0.25, y: center.y };
  const right: PreviewPoint = { id: 2, x: edge * 0.75, y: center.y };
  const base = await previewPixels(ui);
  tapTwice(input, center);
  await new Promise<void>((resolve) => setTimeout(resolve, 330));
  const enlarged = await previewPixels(ui);
  if (zoom.pose.scale < 2 || pixelDifference(base, enlarged) < 5) {
    throw new Error('双击未放大预览');
  }
  input(PreviewPhase.DOWN, [center]);
  input(PreviewPhase.MOVE, [left]);
  input(PreviewPhase.UP, []);
  await new Promise<void>((resolve) => setTimeout(resolve, 170));
  if (selected() !== 0 || pixelDifference(enlarged, await previewPixels(ui)) < 5) {
    throw new Error('放大后拖动异常');
  }
  tapTwice(input, center);
  await new Promise<void>((resolve) => setTimeout(resolve, 330));
  if (pixelDifference(base, await previewPixels(ui)) > 2) {
    throw new Error('双击还原后画面变化');
  }
  input(PreviewPhase.DOWN, [left, right]);
  input(PreviewPhase.MOVE, [{ id: 1, x: 0, y: center.y }, { id: 2, x: edge, y: center.y }]);
  input(PreviewPhase.UP, [right]);
  if (!zoom.ownsTouch || Math.abs(zoom.pose.scale - 2) > 0.01) {
    throw new Error('双指缩放交接异常');
  }
  input(PreviewPhase.MOVE, [{ id: 2, x: center.x, y: center.y }]);
  input(PreviewPhase.UP, []);
  await new Promise<void>((resolve) => setTimeout(resolve, 170));
  if (zoom.ownsTouch || selected() !== 0 || pixelDifference(base, await previewPixels(ui)) < 5) {
    throw new Error('缩放后画面或页码异常');
  }
  select(1);
  await new Promise<void>((resolve) => setTimeout(resolve, 450));
  if (zoom.pose.scale !== 1 || selected() !== 1 || !highlightVisible(ui, 1)) {
    throw new Error('放大时切换缩略图未复位');
  }
}

async function exerciseEditor(host: CropHost, photos: string[], directory: string, checkResults: CheckResults): Promise<void> {
  const inputs = photos.concat([photos[0], photos[1], photos[2]]);
  const pending = ArkCrop.ofMany(inputs).withMaxResultSize(288, 288).withAnimationDuration(0)
    .withItemAspectRatio(3, 16, 9).withItemMimeType(5, 'image/gif').withSkipCropMimeTypes(['image/gif']).start(host);
  try {
    await ready(host, 0);
    const batch = host.batch;
    if (!batch) {
      throw new Error('无法启动多图裁剪');
    }
    batch.current.setRatio(1);
    batch.current.rotate90();
    const first = batch.current.interaction;
    if (!first) {
      throw new Error('未创建首张草稿');
    }
    first.doubleTap({ x: first.box.left + first.box.width * 0.34, y: first.box.top + first.box.height * 0.4 });
    batch.current.onDraw?.();
    const stamp = JSON.stringify(first.frame);
    batch.select(1);
    await ready(host, 1);
    batch.select(2);
    await ready(host, 2);
    batch.select(4);
    await ready(host, 4);
    batch.setSkipped(true);
    batch.select(1);
    batch.select(0);
    await ready(host, 0);
    if (JSON.stringify(batch.current.interaction?.frame) !== stamp || batch.current.interaction?.ratio !== 1) {
      throw new Error('多图切换丢失构图');
    }
    const items = await batch.exportAll(directory);
    host.complete(undefined, items);
    const outcome = await pending;
    if (outcome.cancelled || outcome.items.length !== inputs.length ||
      items[0].outputUri === items[3].outputUri || items[4].status !== CropItemStatus.SKIPPED ||
      items[5].status !== CropItemStatus.UNCHANGED || items[4].outputUri !== inputs[4] ||
      items[5].outputUri !== inputs[5] || items.some((item: CropItemResult, i: number) => item.sourceUri !== inputs[i])) {
      throw new Error('返回顺序、重复图片或原图标记异常');
    }
    await verifyItem(items[0], 0, 288, 288);
    await verifyItem(items[1], 1, 192, 288);
    await verifyItem(items[2], 2, 288, 288);
    await verifyItem(items[3], 3, 288, 162);
    await checkResults(outcome.items);
  } finally {
    if (host.current) {
      host.cancel();
    }
  }
}

async function checkStrict(batch: CropBatch): Promise<void> {
  try {
    if (batch.canSelect(2) || batch.canFinish()) {
      throw new Error('逐张模式允许越过未读图片');
    }
    await batch.load();
    batch.select(1);
    await batch.load();
    batch.select(2);
    await batch.load();
    if (!batch.canFinish()) {
      throw new Error('逐张确认后仍不能完成');
    }
  } finally {
    batch.release();
  }
}

async function checkRetry(photos: string[], dir: string): Promise<void> {
  const missing = dir + '/retry.svg';
  const batch = ArkCrop.ofMany([photos[0], missing]).withMaxResultSize(144, 144).buildBatch();
  try {
    let failed = false;
    try {
      await batch.exportAll(dir);
    } catch (_) {
      failed = batch.failedIndex === 1;
    }
    const files = await fs.listFile(dir);
    if (!failed || files.length !== 1) {
      throw new Error('未能定位失败项');
    }
    const uri = new fileUri.FileUri(photos[1]);
    await fs.copyFile(uri.path, missing);
    const items = await batch.exportAll(dir);
    if (items[0].result?.outputPath !== dir + '/' + files[0]) {
      throw new Error('重试没有复用已完成的图片');
    }
    await verifyItem(items[1], 1, 96, 144);
  } catch (err) {
    throw new Error('重试验证失败，' + (err as Error).message);
  } finally {
    batch.release();
  }
}

async function checkCancel(photos: string[], dir: string): Promise<void> {
  const batch = ArkCrop.ofMany(photos).withMaxResultSize(144, 144).buildBatch();
  let cancelled = false;
  try {
    await batch.exportAll(dir, (position: number) => {
      if (position === 2) {
        batch.release();
      }
    });
  } catch (_) {
    cancelled = true;
  } finally {
    batch.release();
  }
  await new Promise<void>((resolve) => setTimeout(resolve, 150));
  try {
    if (!cancelled || (await fs.listFile(dir)).length > 0) {
      throw new Error('取消后遗留未交付文件');
    }
  } catch (err) {
    throw new Error('取消验证失败，' + (err as Error).message);
  }
}

// All files live under a new throwaway subdirectory. Never clean the caller's sources.
export async function checkBatch(host: CropHost, photos: string[], cache: string, checkResults: CheckResults): Promise<void> {
  const root = cache + '/batch_check_' + util.generateRandomUUID();
  try {
    await fs.mkdir(root);
    await exerciseEditor(host, photos, root, checkResults);
    await checkStrict(ArkCrop.ofMany(photos).withAllowSkip(false).buildBatch());
    await checkRetry(photos, root + '/retry');
    await checkCancel(photos, root + '/cancel');
  } catch (err) {
    throw new Error('多图自检失败，' + (err as Error).message);
  } finally {
    try {
      await fs.rmdir(root);
    } catch (_) {
      console.warn('ArkCrop batch test temporary directory cleanup failed');
    }
  }
}
