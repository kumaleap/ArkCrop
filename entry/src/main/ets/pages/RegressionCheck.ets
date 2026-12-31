import { ArkCrop, CropFormat, CropHost, CropController, CropBatch } from '@ark/crop';
import { fileIo as fs, fileUri } from '@kit.CoreFileKit';
import { image } from '@kit.ImageKit';
import { util } from '@kit.ArkTS';
import { UIContext } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';

// Synthetic files only. The two colors have the same encoded length, so a
// cache keyed by size and geometry would give an incorrect hit on replacement.
async function sample(path: string, color: string, large: boolean = false): Promise<void> {
  const width = large ? 8000 : 360;
  const height = large ? 6000 : 240;
  const svg = '<svg xmlns="http://www.w3.org/2000/svg" width="' + width + '" height="' + height +
    '"><rect width="' + width + '" height="' + height + '" fill="' + color + '"/></svg>';
  try {
    const file = await fs.open(path, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY | fs.OpenMode.TRUNC);
    try {
      await fs.write(file.fd, svg);
    } finally {
      await fs.close(file);
    }
  } catch (err) {
    throw new Error('创建裁剪测试图失败，' + (err as Error).message);
  }
}

async function readSample(path: string, center: boolean): Promise<number> {
  const src = image.createImageSource(path);
  let pixels: image.PixelMap | undefined;
  try {
    pixels = await src.createPixelMap({ desiredPixelFormat: image.PixelMapFormat.RGBA_8888 });
    const size = (await pixels.getImageInfo()).size;
    const buffer = new ArrayBuffer(pixels.getPixelBytesNumber());
    await pixels.readPixelsToBuffer(buffer);
    const offset = center ? (Math.floor(size.height / 2) * size.width + Math.floor(size.width / 2)) * 4 : 0;
    return new Uint8Array(buffer)[offset + 1];
  } finally {
    try {
      await pixels?.release();
    } finally {
      await src.release();
    }
  }
}

async function failOnSecond(batch: CropBatch, dir: string): Promise<void> {
  try {
    await batch.exportAll(dir);
  } catch (err) {
    if (batch.failedIndex === 1) {
      return;
    }
    throw err as Error;
  }
  throw new Error('缺失的第二张图片未触发失败');
}

async function checkBatchEdits(dir: string): Promise<void> {
  const first = dir + '/first.svg';
  const second = dir + '/second.svg';
  await sample(first, '#ff0000');
  const batch = ArkCrop.ofMany([fileUri.getUriFromPath(first), second]).withMaxResultSize(180, 180).buildBatch();
  try {
    await batch.load();
    await failOnSecond(batch, dir);
    await sample(first, '#00ff00');
    batch.select(0);
    await batch.load();
    await sample(second, '#0000ff');
    batch.select(1);
    await batch.load();
    const pending = batch.exportAll(dir);
    batch.current.rotate90();
    const items = await pending;
    const replacement = items[0].result;
    const snapshot = items[1].result;
    if (!replacement || await readSample(replacement.outputPath, true) < 220) {
      throw new Error('同尺寸替换后仍然导出了旧图片');
    }
    if (!snapshot || snapshot.width !== 180 || snapshot.height !== 120 || snapshot.crop.degrees !== 0 ||
      batch.current.interaction?.frame.degrees !== 90) {
      throw new Error('导出期间的旋转影响了已提交的裁剪');
    }
    batch.current.setRatio(-1);
    const upright = batch.current.outputSize();
    batch.current.rotate90();
    batch.current.setRatio(-1);
    if (upright.width !== 120 || upright.height !== 180 || batch.current.outputSize().width !== 180) {
      throw new Error('原比例未跟随旋转方向');
    }
  } finally {
    batch.release();
  }
}

async function checkLargeAvatar(dir: string): Promise<string> {
  const path = dir + '/large.svg';
  await sample(path, '#168962', true);
  const c = ArkCrop.of(path).withCircleOutput().build();
  try {
    await c.load();
    const expected = c.outputSize();
    const result = await c.exportImage(dir);
    const src = image.createImageSource(result.outputPath);
    try {
      const size = (await src.getImageInfo()).size;
      if (c.preview?.source.width !== 8000 || c.preview.source.height !== 6000 ||
        expected.width < 3900 || expected.width > 4096 || expected.width !== expected.height ||
        result.width !== expected.width || result.height !== expected.height ||
        size.width !== expected.width || size.height !== expected.height) {
        throw new Error('大图输出与编辑页尺寸不一致');
      }
      hilog.info(0x0000, 'ArkCropCheck', 'PASS 8000x6000 avatar, actual PNG edge %{public}d', size.width);
    } finally {
      await src.release();
    }
    return result.outputUri;
  } finally {
    c.release();
  }
}

async function checkBackdrop(ui: UIContext, c: CropController, png: boolean): Promise<void> {
  const box = c.interaction?.box;
  if (!box) {
    throw new Error('未加载透明图片');
  }
  let pixels: image.PixelMap | undefined;
  try {
    pixels = await ui.getComponentSnapshot().get('arkcrop-editor-viewport',
      { scale: 0.5, waitUntilRenderFinished: true });
    const size = (await pixels.getImageInfo()).size;
    const data = new ArrayBuffer(pixels.getPixelBytesNumber());
    await pixels.readPixelsToBuffer(data);
    const bytes = new Uint8Array(data);
    const sx = size.width / (2 * box.left + box.width);
    const sy = size.height / (2 * box.top + box.height);
    // This part of the transparent top-left corner excludes the grid and frame.
    let min = 255;
    let max = 0;
    for (let y = Math.ceil((box.top + 0.03 * box.height) * sy); y < (box.top + 0.13 * box.height) * sy; y++) {
      for (let x = Math.ceil((box.left + 0.03 * box.width) * sx); x < (box.left + 0.13 * box.width) * sx; x++) {
        const green = bytes[(y * size.width + x) * 4 + 1];
        min = Math.min(min, green);
        max = Math.max(max, green);
      }
    }
    if (png ? (min < 180 || max > 245 || max - min < 12) : min < 248) {
      throw new Error((png ? 'PNG 棋盘格' : 'JPEG 白底') + '预览异常 ' + min + '/' + max);
    }
  } catch (err) {
    throw new Error('验证透明背景失败，' + (err as Error).message);
  } finally {
    await pixels?.release();
  }
}

async function checkPreview(ui: UIContext, host: CropHost, uri: string, dir: string, png: boolean): Promise<void> {
  const pending = ArkCrop.of(uri).withFormat(png ? CropFormat.PNG : CropFormat.JPEG)
    .withMaxResultSize(160, 160).withShowCropGrid(false).start(host);
  const c = host.current;
  try {
    for (let i = 0; i < 80 && (c?.interaction?.box.width ?? 0) <= 1; i++) {
      await new Promise<void>((resolve) => setTimeout(resolve, 50));
    }
    if (!c || (c.interaction?.box.width ?? 0) <= 1) {
      throw new Error('透明图片预览未就绪');
    }
    await new Promise<void>((resolve) => setTimeout(resolve, 150));
    await checkBackdrop(ui, c, png);
    if (!png) {
      const jpeg = await c.exportImage(dir);
      if (await readSample(jpeg.outputPath, false) < 248) {
        throw new Error('JPEG 文件透明角未合成白底');
      }
    }
  } finally {
    if (host.current === c) {
      host.cancel();
    }
    await pending;
    await new Promise<void>((resolve) => setTimeout(resolve, 120));
  }
}

export async function checkRegressions(ui: UIContext, host: CropHost, cache: string): Promise<void> {
  const dir = cache + '/crop_regression_' + util.generateRandomUUID();
  try {
    await fs.mkdir(dir);
    await checkBatchEdits(dir);
    hilog.info(0x0000, 'ArkCropCheck', 'PASS rotated original ratio, replaced source and frozen batch');
    const avatar = await checkLargeAvatar(dir);
    await checkPreview(ui, host, avatar, dir, false);
    await checkPreview(ui, host, avatar, dir, true);
    hilog.info(0x0000, 'ArkCropCheck', 'PASS editor pixels: JPEG white, PNG checker and white JPEG export');
  } catch (err) {
    throw new Error('裁剪回归自检失败，' + (err as Error).message);
  } finally {
    try {
      await fs.rmdir(dir);
    } catch (_) {
      console.warn('ArkCrop regression test temporary directory cleanup failed');
    }
  }
}
