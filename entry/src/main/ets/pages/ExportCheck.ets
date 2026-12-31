import { image } from '@kit.ImageKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { ArkCrop, CropResult, CropFormat, CropHost, CropController } from '@ark/crop';

// This check uses only the built-in illustration. It never opens the gallery.
async function validateFile(result: CropResult, width: number, height: number, circle: boolean): Promise<void> {
  let file: fs.File | undefined;
  let source: image.ImageSource | undefined;
  let pixels: image.PixelMap | undefined;
  try {
    file = await fs.open(result.outputPath, fs.OpenMode.READ_ONLY);
    source = image.createImageSource(file.fd);
    const info = await source.getImageInfo();
    if (info.size.width !== width || info.size.height !== height ||
      result.width !== width || result.height !== height || result.sizeBytes < 100 ||
      info.mimeType !== (circle ? CropFormat.PNG : CropFormat.JPEG)) {
      throw new Error('文件尺寸或格式不符：' + info.mimeType + ' ' + info.size.width + '×' + info.size.height);
    }
    pixels = await source.createPixelMap({ desiredPixelFormat: image.PixelMapFormat.RGBA_8888 });
    const rgba = new ArrayBuffer(width * height * 4);
    await pixels.readPixelsToBuffer(rgba);
    const bytes = new Uint8Array(rgba);
    const center = (Math.floor(height / 2) * width + Math.floor(width / 2)) * 4;
    const corners = [3, width * 4 - 1, (height - 1) * width * 4 + 3, bytes.length - 1];
    if (bytes[center + 3] < 250 || (circle && corners.some((i: number) => bytes[i] > 1))) {
      throw new Error('圆形蒙版或中心像素异常');
    }
    if (!circle) {
      // In the rotated sample the lower-left forest is on the left and the sky on the right.
      const row = Math.floor(height * 0.2) * width;
      const forest = (row + Math.floor(width * 0.14)) * 4;
      const sky = (row + Math.floor(width * 0.86)) * 4;
      if (bytes[sky + 1] - bytes[forest + 1] < 50) {
        throw new Error('未按预期顺时针旋转');
      }
    }
    let min = 255;
    let max = 0;
    for (let i = 0; i < bytes.length; i += 4 * 97) {
      if (bytes[i + 3] >= 250) {
        min = Math.min(min, bytes[i]);
        max = Math.max(max, bytes[i]);
      }
    }
    if (max - min < 80) {
      throw new Error('结果缺少预期的明暗变化');
    }
  } catch (err) {
    throw new Error('回读验证失败，' + (err as Error).message);
  } finally {
    try {
      await pixels?.release();
    } finally {
      try {
        await source?.release();
      } finally {
        if (file) {
          try {
            await fs.close(file);
          } catch (_) {
            console.warn('ArkCrop check file close failed');
          }
        }
      }
    }
  }
}

async function removeOutput(result?: CropResult): Promise<void> {
  if (result) {
    try {
      await fs.unlink(result.outputPath);
    } catch (_) {
      console.warn('ArkCrop check output could not be deleted');
    }
  }
}

export async function checkExport(source: string, directory: string): Promise<void> {
  for (let n = 0; n < 2; n++) {
    const circle = n === 1;
    const builder = ArkCrop.of(source).withMaxResultSize(384, 384);
    if (circle) {
      builder.withCircleOutput();
    }
    const controller = builder.build();
    let result: CropResult | undefined;
    try {
      await controller.load();
      if (!circle) {
        controller.rotate90();
      }
      result = await controller.exportImage(directory);
      await validateFile(result, circle ? 384 : 256, 384, circle);
    } catch (err) {
      throw new Error((circle ? 'PNG' : 'JPEG') + '：' + (err as Error).message);
    } finally {
      controller.release();
      await removeOutput(result);
    }
  }
}

// Write EXIF to a disposable JPEG, then re-import its URI as a camera image.
export async function checkOrientation(sample: string, directory: string): Promise<void> {
  const original = ArkCrop.of(sample).withMaxResultSize(768, 768).build();
  let input: CropResult | undefined;
  let output: CropResult | undefined;
  try {
    await original.load();
    input = await original.exportImage(directory);
    const exifSource = image.createImageSource(input.outputPath);
    try {
      await exifSource.modifyImageProperty(image.PropertyKey.ORIENTATION, '6');
    } finally {
      await exifSource.release();
    }
    const rotated = ArkCrop.of(input.outputUri).withMaxResultSize(384, 384).build();
    try {
      await rotated.load();
      output = await rotated.exportImage(directory);
      await validateFile(output, 256, 384, false);
    } finally {
      rotated.release();
    }
  } catch (err) {
    throw new Error('EXIF 方向检查失败，' + (err as Error).message);
  } finally {
    original.release();
    await removeOutput(input);
    await removeOutput(output);
  }
}

async function checkInteraction(controller: CropController, avatar: boolean): Promise<void> {
  const i = controller.interaction;
  if (!i || !controller.onDraw || i.controls.rotateEnabled === avatar ||
    i.controls.freeStyleCropEnabled === avatar || i.controls.gridOnGestureOnly !== avatar) {
    throw new Error('手势设置未生效');
  }
  const x = i.box.left + i.box.width / 2;
  const y = i.box.top + i.box.height / 2;
  const width = i.frame.width;
  const wait = i.controls.animationDuration + 60;
  i.begin({ x: x, y: y });
  i.move({ x: x, y: y + 70 });
  if (i.visibleFrame.centerY === i.frame.centerY) {
    throw new Error('拖动越界时缺少阻尼');
  }
  controller.onDraw();
  i.end();
  controller.onDraw(true);
  await new Promise<void>((resolve) => setTimeout(resolve, wait));
  i.doubleTap({ x: x, y: y });
  controller.onDraw(true);
  await new Promise<void>((resolve) => setTimeout(resolve, wait));
  if (i.frame.width >= width) {
    throw new Error('双击未放大');
  }
  i.begin({ x: x - 50, y: y }, { x: x + 50, y: y });
  i.move({ x: x, y: y - 75 }, { x: x, y: y + 75 });
  i.end();
  controller.onDraw();
  if (Math.abs(i.frame.degrees - (avatar ? 0 : 90)) > 0.01 || i.frame.width < width / i.controls.maxScaleMultiplier - 0.01) {
    throw new Error('旋转开关或缩放上限异常');
  }
  if (!avatar) {
    controller.setRatio(1);
    await new Promise<void>((resolve) => setTimeout(resolve, wait));
    controller.rotateTo(7, false);
    controller.rotateTo(0);
  }
  controller.reset();
  await new Promise<void>((resolve) => setTimeout(resolve, wait));
  if (Math.abs(i.frame.width - width) > 0.01 || i.frame.degrees !== 0) {
    throw new Error('重置未还原初始构图');
  }
}

// A cold-start probe only. The regular "导出自检" button stays on the demo page.
export async function checkEditor(host: CropHost, source: string): Promise<void> {
  for (let mode = 0; mode < 2; mode++) {
    const request = ArkCrop.of(source).withAnimationDuration(140).withMaxScaleMultiplier(3)
      .withScaleEnabled(true).withDoubleTapZoom(true).withFreeStyleCropEnabled(true)
      .withCropDragSmoothToCenter(true);
    if (mode === 1) {
      request.withCircleOutput();
    } else {
      request.withShowCropGrid(true).withRotateEnabled(true);
    }
    const pending = request.start(host);
    const controller = host.current;
    let ready = false;
    try {
      for (let attempt = 0; attempt < 60; attempt++) {
        await new Promise<void>((resolve) => setTimeout(resolve, 50));
        if (!controller || host.current !== controller) {
          break;
        }
        const interaction = controller.interaction;
        if (interaction && controller.onDraw && interaction.box.width > 1 && interaction.box.height > 1) {
          await checkInteraction(controller, mode === 1);
          ready = true;
          break;
        }
      }
    } finally {
      if (host.current === controller) {
        host.cancel();
      }
    }
    const outcome = await pending;
    if (!ready || !outcome.cancelled || host.current) {
      throw new Error((mode === 1 ? '头像' : '单图') + '编辑页未完成布局或未正常关闭');
    }
    // Allow ArkUI to unmount the previous CropEditor before opening a new one.
    await new Promise<void>((resolve) => setTimeout(resolve, 100));
  }
}
