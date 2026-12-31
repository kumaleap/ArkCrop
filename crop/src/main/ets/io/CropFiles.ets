import { image } from '@kit.ImageKit';
import { drawing } from '@kit.ArkGraphics2D';
import { fileIo as fs, fileUri } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { CropGeometry, CropSize } from '../core/CropGeometry';
import { CropFormat, CropResult, ExportJob, SourceInfo, exifOrientation } from '../core/CropModel';
import { DecodePlan, fittedSize, planExport, renderMatrix } from '../core/CropPlan';

export interface Preview {
  source: SourceInfo;
  pixels: image.PixelMap;
  size: CropSize;
}

async function openFile(path: string, mode: number): Promise<fs.File> {
  try {
    return await fs.open(path, mode);
  } catch (err) {
    throw new Error('无法打开文件，请检查相册授权或沙箱路径。' + (err as Error).message);
  }
}

async function closeFile(file: fs.File): Promise<void> {
  try {
    await fs.close(file);
  } catch (err) {
    console.warn('ArkCrop close failed: ' + (err as Error).message);
  }
}

async function inspect(source: image.ImageSource): Promise<SourceInfo> {
  const info = await source.getImageInfo();
  let direction = 1;
  try {
    direction = exifOrientation(await source.getImageProperty(image.PropertyKey.ORIENTATION));
  } catch (_) {
    // A missing EXIF orientation is normal for PNG and screenshots.
  }
  if (info.size.width <= 0 || info.size.height <= 0) {
    throw new Error('无法读取图片尺寸');
  }
  if (info.mimeType === 'image/gif' || info.mimeType === 'image/webp') {
    let frames = 1;
    try {
      frames = await source.getFrameCount();
    } catch (_) {
      throw new Error('无法读取图片帧数，请改用静态 JPEG 或 PNG');
    }
    if (frames > 1) {
      throw new Error('暂不支持动图，请选择静态图片');
    }
  }
  return { width: info.size.width, height: info.size.height, orientation: direction };
}

// For unvisited batch entries we only need the header to build the initial crop.
export async function readSourceInfo(uri: string): Promise<SourceInfo> {
  const file = await openFile(uri, fs.OpenMode.READ_ONLY);
  let source: image.ImageSource | undefined;
  try {
    source = image.createImageSource(file.fd);
    return await inspect(source);
  } finally {
    try {
      await source?.release();
    } finally {
      await closeFile(file);
    }
  }
}

export async function loadPreview(uri: string): Promise<Preview> {
  const file = await openFile(uri, fs.OpenMode.READ_ONLY);
  let source: image.ImageSource | undefined;
  let pixels: image.PixelMap | undefined;
  try {
    source = image.createImageSource(file.fd);
    const info = await inspect(source);
    const size = fittedSize(info.width, info.height, 1920);
    pixels = await source.createPixelMap({
      desiredSize: { width: size.width, height: size.height },
      desiredPixelFormat: image.PixelMapFormat.RGBA_8888
    });
    const actual = (await pixels.getImageInfo()).size;
    return { source: info, pixels: pixels, size: { width: actual.width, height: actual.height } };
  } catch (err) {
    await pixels?.release();
    throw err as Error;
  } finally {
    try {
      await source?.release();
    } finally {
      await closeFile(file);
    }
  }
}

async function render(job: ExportJob, output: CropSize, geometry: CropGeometry,
  plan: DecodePlan): Promise<image.PixelMap> {
  const file = await openFile(job.options.sourceUri, fs.OpenMode.READ_ONLY);
  let src: image.ImageSource | undefined;
  let input: image.PixelMap | undefined;
  let target: image.PixelMap | undefined;
  try {
    src = image.createImageSource(file.fd);
    const info = await inspect(src);
    if (info.width !== job.source.width || info.height !== job.source.height ||
      info.orientation !== job.source.orientation) {
      throw new Error('原图已变化，请重新选图');
    }
    const decode: image.DecodingOptions = { desiredPixelFormat: image.PixelMapFormat.RGBA_8888 };
    if (plan.region) {
      decode.desiredRegion = { x: plan.x, y: plan.y, size: { width: plan.width, height: plan.height } };
    } else {
      decode.desiredSize = { width: plan.width, height: plan.height };
    }
    input = await src.createPixelMap(decode);
    const actual = (await input.getImageInfo()).size;
    const transform = new drawing.Matrix();
    transform.setMatrix(renderMatrix(geometry, job.frame, output, plan, {
      width: actual.width, height: actual.height
    }));
    target = image.createPixelMapSync({
      size: { width: output.width, height: output.height },
      pixelFormat: image.PixelMapFormat.RGBA_8888, alphaType: image.AlphaType.PREMUL, editable: true
    });
    if (!target) {
      throw new Error('图片内存不足，请减小导出尺寸');
    }
    const canvas = new drawing.Canvas(target);
    if (job.options.format === CropFormat.JPEG) {
      canvas.clear({ alpha: 255, red: 255, green: 255, blue: 255 });
    } else {
      canvas.clear({ alpha: 0, red: 0, green: 0, blue: 0 });
    }
    if (job.options.circleOutput) {
      const path = new drawing.Path();
      const radius = output.width / 2;
      path.addCircle(radius, radius, radius);
      canvas.clipPath(path, drawing.ClipOp.INTERSECT, true);
    }
    canvas.concatMatrix(transform);
    canvas.drawImage(input, 0, 0, new drawing.SamplingOptions(drawing.FilterMode.FILTER_MODE_LINEAR));
    return target;
  } catch (err) {
    await target?.release();
    throw err as Error;
  } finally {
    try {
      await input?.release();
    } finally {
      try {
        await src?.release();
      } finally {
        await closeFile(file);
      }
    }
  }
}

async function encode(pixels: image.PixelMap, path: string, format: CropFormat, quality: number): Promise<void> {
  const file = await openFile(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
  let packer: image.ImagePacker | undefined;
  try {
    packer = image.createImagePacker();
    await packer.packToFile(pixels, file.fd, { format: format, quality: quality });
  } catch (err) {
    throw new Error('无法编码裁剪结果。' + (err as Error).message);
  } finally {
    try {
      await packer?.release();
    } finally {
      await closeFile(file);
    }
  }
}

export async function writeCrop(job: ExportJob): Promise<CropResult> {
  const o = job.options;
  const g = new CropGeometry(job.source.width, job.source.height, job.source.orientation);
  const exportPlan = planExport(g, job.frame, o.maxWidth, o.maxHeight);
  const size = exportPlan.size;
  const name = 'arkcrop_' + util.generateRandomUUID() + (o.format === CropFormat.PNG ? '.png' : '.jpg');
  const finalPath = job.directory + '/' + name;
  const outputUri = fileUri.getUriFromPath(finalPath);
  const temp = finalPath + '.part';
  try {
    if (!await fs.access(job.directory)) {
      await fs.mkdir(job.directory, true);
    }
  } catch (err) {
    throw new Error('无法创建输出目录。' + (err as Error).message);
  }
  const pixels = await render(job, size, g, exportPlan.decode);
  try {
    await encode(pixels, temp, o.format, o.quality);
    const bytes = (await fs.stat(temp)).size;
    if (bytes <= 0) {
      throw new Error('导出文件为空');
    }
    await fs.rename(temp, finalPath);
    return {
      sourceUri: o.sourceUri, outputPath: finalPath, outputUri: outputUri,
      width: size.width, height: size.height, sizeBytes: bytes, format: o.format,
      circular: o.circleOutput, crop: job.frame
    };
  } catch (err) {
    try {
      if (await fs.access(temp)) {
        await fs.unlink(temp);
      }
    } catch (_) {
      console.warn('ArkCrop could not remove its partial output');
    }
    throw err as Error;
  } finally {
    await pixels.release();
  }
}
