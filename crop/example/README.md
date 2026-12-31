# ArkCrop 使用示例

以下函数接收可读图片 URI 或应用沙箱绝对路径。调用默认编辑页前，在页面声明 `@State private host: CropHost = new CropHost()`，并在 `this.host.current` 有值时显示 `CropEditor({ host: this.host })`。完整页面见 [接入指南](../README.md)。

## 编辑头像

取消时返回空字符串。需要长期保存时传入应用的 `filesDir`。

```typescript
import { ArkCrop, CropHost } from '@ark/crop';

async function editAvatar(host: CropHost, uri: string, filesDir: string): Promise<string> {
  const outcome = await ArkCrop.of(uri)
    .withCircleOutput()
    .withOutputDir(filesDir)
    .withMaxResultSize(512, 512)
    .start(host);
  return outcome.result?.outputUri ?? '';
}
```

## 逐张裁剪

首张按 16∶9 裁剪，其余项按 1∶1 裁剪。动图使用已知 MIME 类型或路径后缀过滤。至少要有一张可编辑的图片。

```typescript
import { ArkCrop, CropHost, CropItemResult } from '@ark/crop';

async function editAlbum(host: CropHost, uris: string[]): Promise<CropItemResult[]> {
  const outcome = await ArkCrop.ofMany(uris)
    .withAspectRatio(1, 1)
    .withItemAspectRatio(0, 16, 9)
    .withSkipCropMimeTypes(['image/gif'])
    .withAllowSkip(false)
    .start(host);
  return outcome.items;
}
```

## 直接生成封面

只需要居中裁剪时可以在应用内直接调用。控制器释放后，已交付的文件仍由调用方管理。

```typescript
import { ArkCrop, CropResult } from '@ark/crop';

async function makeCover(uri: string, filesDir: string): Promise<CropResult> {
  const controller = ArkCrop.of(uri)
    .withAspectRatio(16, 9)
    .withMaxResultSize(1280, 720)
    .build();
  try {
    await controller.load();
    return await controller.exportImage(filesDir);
  } finally {
    controller.release();
  }
}
```
