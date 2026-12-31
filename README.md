# ArkCrop 图片裁剪库 - 鸿蒙版本

[![License](https://img.shields.io/badge/license-Apache%202.0-blue.svg)](LICENSE)
[![Version](https://img.shields.io/badge/version-1.0.0-green.svg)](crop/oh-package.json5)

ArkCrop 是一个 HarmonyOS ArkTS 图片裁剪库，参考 [uCrop](https://github.com/Yalantis/uCrop) 与 [PictureSelector 的 ucrop 模块](https://github.com/LuckSiege/PictureSelector/tree/v3.11.2/ucrop) 设计。用几行代码即可打开单图、头像或多图编辑页，也可以嵌入自定义界面，或直接生成指定比例的封面。

<p align="center">
  <img src="ArkCrop.gif" alt="ArkCrop 自由裁剪、双击放大、多图切换和头像导出示意" width="300" />
</p>

## 目录

- [特性](#特性)
- [安装](#安装)
- [初始化](#初始化)
- [快速开始](#快速开始)
- [结果语义](#结果语义)
- [详细 API](#详细-api)
- [高级用法](#高级用法)
- [常见问题](#常见问题)
- [使用示例](crop/example/README.md)
- [真机 Demo 与测试](docs/DEVELOPMENT.md)
- [发布到 OpenHarmony 中心仓](docs/PUBLISH.md)
- [更新日志](crop/CHANGELOG.md)
- [许可证](#许可证)

## 特性

- 支持自由裁剪、原比例、固定比例、圆形头像，以及按图片分别配置比例的多图裁剪。
- 支持拖动、双指缩放与旋转、双击放大、角度微调、边界回弹和重置。
- 校正八种 EXIF 方向，支持 JPEG 白底和 PNG 透明输出。
- 多图独立保存构图，按输入顺序返回结果，支持逐张确认、保留原图和失败重试。
- 使用后台任务导出，按裁剪区域和解码预算处理大图。没有第三方运行时依赖。

同一张图片按相同选区裁剪，左侧为原图选区，中间为方形 JPEG，右侧为透明圆形 PNG。棋盘格表示透明区域。

![原图选区、方形裁剪与圆形头像效果对比](example.png)

## 安装

要求 HarmonyOS 5.0.0（API 12）及以上。下面两种方式任选一种，在使用 ArkCrop 的应用模块目录执行。

### OHPM 中心仓

中心仓上架后使用以下命令安装。可先用 `ohpm info @ark/crop latest` 确认已上线的版本。

```bash
ohpm install @ark/crop
```

### 本地 HAR

从 [GitHub Release v1.0.0](https://github.com/kumaleap/ArkCrop/releases/tag/v1.0.0) 下载 HAR，也可以从源码构建。将文件放到应用模块目录后安装。

```bash
ohpm install ./ark-crop-1.0.0.har
```

## 初始化

ArkCrop 无需在 `UIAbility` 中注册全局对象。每个宿主页面用 `@State` 保存一个 `CropHost`，根据 `host.current` 显示编辑页，在 `onBackPress()` 中把系统返回交给 `host.cancel()`。同一宿主同时只能打开一个裁剪请求。

下面的页面可直接接入应用。点击按钮后使用系统选择器选取一张图片，完成裁剪后在原页面显示结果。

```typescript
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { ArkCrop, CropEditor, CropHost } from '@ark/crop';

@Entry
@Component
struct CropPage {
  @State private host: CropHost = new CropHost();
  @State private preview: string = '';
  @State private message: string = '';

  onBackPress(): boolean {
    return this.host.cancel();
  }

  private async pickAndCrop(): Promise<void> {
    this.message = '';
    try {
      const picker = new photoAccessHelper.PhotoViewPicker();
      const selected = await picker.select({
        MIMEType: photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE,
        maxSelectNumber: 1
      });
      if (selected.photoUris.length === 0) {
        return;
      }
      const outcome = await ArkCrop.of(selected.photoUris[0])
        .withMaxResultSize(2048, 2048)
        .start(this.host);
      if (outcome.result) {
        this.preview = outcome.result.outputUri;
      }
    } catch (err) {
      this.message = (err as Error).message;
    }
  }

  build() {
    if (this.host.current) {
      CropEditor({ host: this.host })
    } else {
      Column({ space: 16 }) {
        Button('选择并裁剪').onClick(() => { this.pickAndCrop(); })
        if (this.preview) {
          Image(this.preview).width('90%').height(300).objectFit(ImageFit.Contain)
        }
        if (this.message) {
          Text(this.message)
        }
      }.width('100%').height('100%').justifyContent(FlexAlign.Center)
    }
  }
}
```

## 快速开始

下列片段可放在上述页面的异步方法里。`uri` 为可读图片 URI 或应用沙箱内的绝对路径，`uris` 为图片列表。

### 单图裁剪

省略 `withAspectRatio()` 时默认自由裁剪。生成 16∶9 封面时可以锁定比例并限制输出尺寸。

```typescript
const cover = await ArkCrop.of(uri)
  .withAspectRatio(16, 9)
  .withMaxResultSize(1280, 720)
  .start(this.host);
if (cover.result) {
  this.preview = cover.result.outputUri;
}
```

### 圆形头像

`withCircleOutput()` 输出四角透明的 PNG。只想在编辑时看到圆形遮罩、保存完整方图时，改用 `withCirclePreview()`。

```typescript
const avatar = await ArkCrop.of(uri)
  .withCircleOutput()
  .withMaxResultSize(512, 512)
  .start(this.host);
if (avatar.result) {
  this.preview = avatar.result.outputUri;
}
```

### 多图裁剪

以下示例接收至少两张图片，第二张锁定为 4∶3。默认允许跳选，未打开的图片按初始构图居中裁剪。设置 `withAllowSkip(false)` 后需依次查看每张可编辑图片。

```typescript
const album = await ArkCrop.ofMany(uris)
  .withItemAspectRatio(1, 4, 3)
  .withMaxResultSize(2048, 2048)
  .start(this.host);
for (const item of album.items) {
  console.info('图片', item.index, item.status, item.outputUri);
}
```

## 结果语义

`start(host)` 返回 `Promise<CropOutcome>`。单图完成后读 `outcome.result`，多图完成后按输入顺序读 `outcome.items`。取消时 `cancelled` 为 `true`，`items` 为空数组。默认编辑页会提示加载和导出错误。参数无效、宿主已占用等情况需要调用方捕获异常。

| 项目状态 | `outputUri` | `result` | 文件归属 |
| --- | --- | --- | --- |
| `cropped` | 新文件 | `CropResult` | 成功交付后由调用方管理 |
| `skipped` | 用户选择保留的原图 | 无 | 保留输入文件 |
| `unchanged` | 按类型过滤的原文件 | 无 | 保留输入文件 |

同一个 URI 可多次出现，使用 `item.index` 区分。清理缓存时只处理自己持有的裁剪结果，切勿删除保留的原图。

| `CropResult` 字段 | 含义 |
| --- | --- |
| `sourceUri` | 原始输入路径或 URI |
| `outputUri`、`outputPath` | 用于显示的 URI 和用于文件操作的沙箱路径 |
| `width`、`height`、`sizeBytes` | 输出像素宽高和文件字节数 |
| `format`、`circular` | JPEG 或 PNG，以及是否裁成透明圆形 |
| `crop` | 方向归正后原图上的中心、宽高和顺时针角度，位置与长度以像素为单位 |

## 详细 API

### 输入和输出

| 链式调用 | 行为 |
| --- | --- |
| `ArkCrop.of(uri)` | 接受可读的本地图片 URI 或沙箱绝对路径。请保证源文件在整个编辑期可读 |
| `withAspectRatio(4, 3)` | 锁定裁剪框比例。省略时默认自由裁剪，可切换原比例、1:1、4:3、16:9、9:16。原比例会跟随 90° 旋转交换宽高 |
| `withCirclePreview()` | 锁定正方形，显示圆形遮罩。导出仍为完整正方形 |
| `withCircleOutput()` | 设为 1:1、圆形预览和透明 PNG。不能再指定非方形比例或 JPEG |
| `withFormat(CropFormat.JPEG, 92)` | 默认 JPEG，质量 94。JPEG 预览和导出都将透明区域合成白底。PNG 预览显示棋盘格，文件保留透明通道 |
| `withMaxResultSize(w, h)` | 默认 4096 × 4096 上限，等比缩小，不放大小图。每边可指定 1 至 8192，结果总像素最多 16 Mi |
| `withOutputDir(path)` | 应用可写沙箱目录。默认编辑页使用 cacheDir。期望长期保存可传 filesDir |
| `start(host)` | 返回 `Promise<CropOutcome>`。取消时 `cancelled` 为 true，不返回文件 |
| `build()` | 获取独立的 `CropController`，供自定义界面或程序化裁剪使用 |

### 多图配置

| 调用 | 约定 |
| --- | --- |
| `ofMany(uris)` | 非空列表。按从 0 开始的下标保存草稿，同一 URI 可以重复出现 |
| `withAllowSkip(false)` | 禁止手动跳过和越过未查看的图片。默认允许跳选 |
| `withItemAspectRatio(i, x, y)` | 给第 i 项指定固定比例，优先于通用比例。圆形模式只接受正方形 |
| `withSkipCropMimeTypes(['image/gif'])` | 过滤指定类型。音视频自动保留原文件。至少需要一项可裁剪 |
| `withItemMimeType(i, mime)` | 为不带后缀的 URI 指定已知 MIME。未指定时按路径后缀判断过滤规则 |
| `buildBatch()` | 用于自定义界面。先 `await batch.load()`，用 `batch.current` 取得控制器。切换调用 `batch.select(i)` 后再次加载。用 `setSkipped(true)` 保留当前原图，`await batch.exportAll(directory)` 有序导出，退出时调用 `batch.release()` |

### 手势与动画

| 配置 | 默认值及行为 |
| --- | --- |
| `withScaleEnabled(on)` | 默认开启。关闭后禁用双指缩放和双击放大，保留平移 |
| `withRotateEnabled(on)` | 单图默认开启双指旋转，头像默认关闭。单图仍可通过刻度尺与 90° 按钮主动调整角度。头像仅在显式开启后显示旋转工具 |
| `withDoubleTapZoom(on)` | 默认开启。双击围绕落点放大，从铺满裁剪框到最大倍率分五档。达到上限后再次双击恢复铺满 |
| `withMaxScaleMultiplier(n)` | 默认 10，需为不小于 1 的有限数。按当前角度与框比例计算铺满倍率。小图的缩放受可用像素限制。自由框可单独缩小选区 |
| `withFreeStyleCropEnabled(on)` | 默认开启。关闭后从原比例开始，可切换预设比例。固定比例与头像模式始终锁定框 |
| `withCropDragSmoothToCenter(on)` | 默认开启。自由框拖边后选区与图片一起居中并放大。关闭后保留松手位置 |
| `withShowCropGrid(show, onlyOnGesture)` | 单图默认常显，头像默认仅操作时显示。传 `false` 隐藏，传 `true` 常显，传 `true, true` 仅操作时显示 |
| `withAnimationDuration(ms)` | 默认 300 毫秒，接受非负整数。传 0 立即完成回弹、居中、双击、比例切换、旋转和重置 |

拖动或捏合触及边界时预览保留阻尼，松手后按屏幕刷新节奏回到有效区域。导出使用已校正的选区，动画过渡帧不参与编码。头像通过 `withCircleOutput()` 输出透明 PNG，也可通过 `withCirclePreview()` 保留方形图片。

## 高级用法

### 嵌入裁剪组件

用 `build()` 创建控制器并 `await controller.load()`。在有确定宽高的布局中使用 `CropView({ controller: controller })`。通过 `rotate90()`、`rotateTo(degrees, finished)`、`reset()`、`setRatio()` 和 `outputSize()` 控制编辑。固定比例与头像模式不能切换比例。页面退出时调用 `release()`，下一次编辑新建控制器。

### 无界面导出

以下示例使用应用传入的沙箱目录，直接居中裁剪一张 4∶3 的图片。

```typescript
import { ArkCrop, CropResult } from '@ark/crop';

async function cropCover(uri: string, filesDir: string): Promise<CropResult> {
  const controller = ArkCrop.of(uri).withAspectRatio(4, 3).build();
  try {
    await controller.load();
    return await controller.exportImage(filesDir);
  } finally {
    controller.release();
  }
}
```

### 多图草稿与重试

列表只保留当前大图预览。快速切图时按顺序调度解码并忽略过期请求。`exportAll()` 在第一次进度回调前保存所有项目的构图、参数和跳过状态。自定义页面随后调整构图不会改变这次导出。请保证源文件在导出期间可读且内容稳定。

导出失败时会定位到失败项，可重新载入或调整后再次点「完成」。仅当本轮已生成的文件仍在、导出参数和构图相同、源文件内容摘要一致时才复用。外部相册 URI 或无法可靠读取摘要的来源会重新导出。退出时清理本轮未交付文件，已经开始的编码会在结束后清理。全部成功交付后由调用方管理生成的文件。

### 大图和格式限制

- 预览按最长边 1920 解码，保存时重新读取源图。预览与输出共用一套源图坐标变换，支持八种 EXIF 方向。
- 使用 TaskPool 在后台完成解码、离屏绘制和编码。优先选择整图缩放或精确局部解码。若目标尺寸超出预算，自动按比例减小到可用尺寸。解码上限为 20 Mi 像素、单边 10000 像素，输出上限为 16 Mi 像素。编辑页、`controller.outputSize()` 和导出共用同一尺寸计算。例如 8000 × 6000 的居中圆形头像按默认配置输出 3965 × 3965。
- 面向静态图片。动态 GIF、动态 WebP 不转换为首帧。输出重新编码，不复制原文件的定位等 EXIF 信息。遇到不支持的动图时可在允许跳过的多图会话中保留原图。

## 常见问题

### 为什么头像四角没有透明？

`withCirclePreview()` 只改变遮罩。需要真正的圆形文件时使用 `withCircleOutput()`，并保留 PNG 格式和 1∶1 比例。

### 为什么导出尺寸小于设置值？

`withMaxResultSize()` 指定宽高上限。小图不会放大，大图可能受到总像素或解码预算限制。编辑时可读取 `controller.outputSize()`，导出后以 `result.width` 和 `result.height` 为准。

### 为什么没打开的图片也生成了新文件？

允许跳选时，未打开的图片仍按初始比例导出。要沿用输入，请选择「保留原图」或配置 MIME 类型过滤。URI 没有后缀时可用 `withItemMimeType()` 指定类型。

### 裁剪结果会自动保存到图库吗？

默认编辑页写入应用的 `cacheDir`。需要长期保存时可传 `withOutputDir(filesDir)`。导入系统图库由宿主应用负责，示例工程使用 `SaveButton` 获取用户授权。

## 许可证

本项目采用 [Apache 2.0](LICENSE) 许可证。
