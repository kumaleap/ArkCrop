import { PreviewZoom, PreviewPoint, PreviewPhase, PreviewPose } from './PreviewZoom';
import { checkBatch, checkPreviewSwitching, checkPreviewZoom } from './BatchCheck';
import { fileIo as fs, fileUri } from '@kit.CoreFileKit';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { checkExport, checkEditor, checkOrientation } from './ExportCheck';
import { checkRegressions } from './RegressionCheck';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { common } from '@kit.AbilityKit';
import { ArkCrop, CropEditor, CropFormat, CropHost, CropResult, CropItemResult } from '@ark/crop';

const mint = '#99EACB';
const ink = '#102B25';
const dim = '#A7B9BF';
const panel = '#1D282E';

@Component
struct AlphaGrid {
  private canvas: CanvasRenderingContext2D = new CanvasRenderingContext2D();

  build() {
    Canvas(this.canvas).width('100%').height('100%')
      .onReady(() => {
        const c = this.canvas;
        c.fillStyle = '#E2E6E8';
        c.fillRect(0, 0, c.width, c.height);
        c.fillStyle = '#C3CED0';
        for (let y = 0; y < c.height; y += 12) {
          for (let x = (y / 12 % 2) * 12; x < c.width; x += 24) {
            c.fillRect(x, y, 12, 12);
          }
        }
      })
  }
}

@Entry
@Component
struct Index {
  @State private host: CropHost = new CropHost();
  @State private source: string = '';
  @State private multi: boolean = false;
  @State private allowSkip: boolean = true;
  @State private selectedPhotos: string[] = [];
  @State private batchItems: CropItemResult[] = [];
  @State private resultIndex: number = 0;
  private zoom: PreviewZoom = new PreviewZoom();
  @State private previewPose: PreviewPose = { scale: 1, x: 0, y: 0 };
  private previewWidth: number = 0;
  private previewHeight: number = 0;
  private originalRatios: number[] = [];
  private resultPager: SwiperController = new SwiperController();
  private resultStrip: Scroller = new Scroller();
  @State private savedIndices: number[] = [];
  private readonly fixtures: string[] = ['summit.svg', 'beacon.svg', 'dunes.svg'];
  @State private avatar: boolean = false;
  @State private png: boolean = false;
  @State private maxEdge: number = 2048;
  @State private quality: number = 92;
  @State private working: boolean = false;
  @State private notice: string = '';
  @State private result?: CropResult = undefined;
  @State private showingResult: boolean = false;
  @State private saved: boolean = false;
  @State private expanded: boolean = false;
  @State private scaleEnabled: boolean = true;
  @State private rotateEnabled: boolean = true;
  @State private avatarRotate: boolean = false;
  @State private doubleTap: boolean = true;
  @State private maxZoom: number = 10;
  @State private freeStyle: boolean = true;
  @State private recenter: boolean = true;
  @State private grid: number = 2;
  @State private avatarGrid: number = 1;
  @State private duration: number = 300;
  private sizes: number[] = [512, 1024, 2048, 4096];

  aboutToAppear(): void {
    if (AppStorage.get<boolean>('arkcropRunCheck')) {
      AppStorage.set('arkcropRunCheck', false);
      this.runCheck(true);
    }
  }

  private async runCheck(includeEditor: boolean = false): Promise<void> {
    if (this.working) {
      return;
    }
    this.working = true;
    this.notice = '正在验证内置图的 JPEG 和 PNG 导出…';
    try {
      const source = await this.sample();
      await checkExport(source, this.contextOfPage().cacheDir);
      hilog.info(0x0000, 'ArkCropCheck', 'PASS JPEG rotation, PNG alpha, output size');
      if (includeEditor) {
        await checkOrientation(source, this.contextOfPage().cacheDir);
        hilog.info(0x0000, 'ArkCropCheck', 'PASS JPEG URI import and EXIF orientation 6');
        await checkEditor(this.host, source);
        hilog.info(0x0000, 'ArkCropCheck', 'PASS regular and avatar layout, zoom, rebound, rotation, reset and cancel');
        await checkRegressions(this.getUIContext(), this.host, this.contextOfPage().cacheDir);
        await checkBatch(this.host, await this.sampleSet(), this.contextOfPage().cacheDir,
          (items: CropItemResult[]) => this.checkResults(items));
        hilog.info(0x0000, 'ArkCropCheck', 'PASS batch switching, drafts, ordered output, skip, strict mode, retry and cancellation');
        this.multi = true;
      }
      this.notice = includeEditor ? '自检通过 · 单图、头像和多图导出均正常' :
        '自检通过 · JPEG 旋转、PNG 透明四角和输出尺寸均正常';
    } catch (err) {
      this.notice = '导出自检失败：' + (err as Error).message;
      hilog.error(0x0000, 'ArkCropCheck', 'FAIL %{public}s', this.notice);
    } finally {
      this.working = false;
    }
  }

  onBackPress(): boolean {
    if (this.host.cancel()) {
      return true;
    }
    if (this.showingResult) {
      if (this.previewPose.scale > 1) {
        this.resetPreview(true);
        return true;
      }
      this.resetPreview();
      this.showingResult = false;
      this.notice = '';
      return true;
    }
    return false;
  }

  private contextOfPage(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext;
  }

  private async choose(): Promise<void> {
    if (this.working) {
      return;
    }
    this.notice = '';
    this.working = true;
    try {
      const options = new photoAccessHelper.PhotoSelectOptions();
      options.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
      options.maxSelectNumber = this.multi ? 9 : 1;
      options.isEditSupported = false;
      const selected = await new photoAccessHelper.PhotoViewPicker().select(options);
      if (selected.photoUris.length > 0) {
        if (this.multi) {
          this.selectedPhotos = selected.photoUris.slice();
        } else {
          this.source = selected.photoUris[0];
        }
      }
    } catch (err) {
      this.notice = '选图失败：' + (err as Error).message;
    } finally {
      this.working = false;
    }
  }

  private async sample(name: string = 'summit.svg'): Promise<string> {
    const context = this.contextOfPage();
    const path = context.cacheDir + '/arkcrop_' + name;
    try {
      const bytes = await context.resourceManager.getRawFileContent(name);
      const file = await fs.open(path, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      try {
        const count = await fs.write(file.fd, bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength));
        if (count !== bytes.byteLength) {
          throw new Error('示例图写入不完整');
        }
      } finally {
        await fs.close(file);
      }
      return path;
    } catch (err) {
      throw new Error('读取示例图片失败。' + (err as Error).message);
    }
  }

  private async sampleSet(): Promise<string[]> {
    const uris: string[] = [];
    for (const name of this.fixtures) {
      uris.push(fileUri.getUriFromPath(await this.sample(name)));
    }
    return uris;
  }

  private updatePreviewBounds(): void {
    const result = this.batchItems[this.resultIndex]?.result;
    const ratio = result ? result.width / result.height : (this.originalRatios[this.resultIndex] ?? 1);
    this.zoom.layout(this.previewWidth, this.previewHeight, ratio);
    this.previewPose = this.zoom.pose;
  }

  private showPreviewPose(animate: boolean): void {
    const pose = this.zoom.pose;
    if (animate) {
      this.getUIContext().animateTo({ duration: 190, curve: Curve.EaseOut }, () => {
        this.previewPose = pose;
      });
    } else {
      this.previewPose = pose;
    }
  }

  private resetPreview(animate: boolean = false): void {
    this.zoom.reset();
    this.showPreviewPose(animate);
  }

  private previewInput(phase: PreviewPhase, points: PreviewPoint[]): void {
    const before = this.zoom.pose;
    const animate = this.zoom.update(phase, points, Date.now());
    if (this.zoom.pose !== before) {
      this.showPreviewPose(animate);
    }
  }

  private previewTouch(event: TouchEvent): void {
    const phase = event.type === TouchType.Down ? PreviewPhase.DOWN :
      event.type === TouchType.Move ? PreviewPhase.MOVE :
        event.type === TouchType.Up ? PreviewPhase.UP : PreviewPhase.CANCEL;
    const points: PreviewPoint[] = [];
    for (const touch of event.touches) {
      if (phase === PreviewPhase.UP && event.changedTouches.some((t: TouchObject) => t.id === touch.id)) {
        continue;
      }
      points.push({ id: touch.id, x: touch.x, y: touch.y });
    }
    points.sort((a: PreviewPoint, b: PreviewPoint) => a.id - b.id);
    this.previewInput(phase, points);
  }

  private selectThumbnail(n: number): void {
    // Swipes and thumbnail jumps both commit through the same onChange.
    this.resultPager.changeIndex(n, false);
  }

  private onPageChanged(n: number): void {
    if (!this.showingResult || n < 0 || n >= this.batchItems.length || n === this.resultIndex) {
      return;
    }
    this.showBatchItem(n);
    this.resultStrip.scrollToIndex(n, true, ScrollAlign.CENTER);
  }

  private showBatchItem(n: number): void {
    this.resetPreview();
    this.resultIndex = n;
    this.updatePreviewBounds();
    this.result = this.batchItems[n].result;
    this.saved = this.savedIndices.includes(n);
    this.notice = '';
  }

  // Only the cold-start test supplies the built-in fixtures here.
  private async checkResults(items: CropItemResult[]): Promise<void> {
    this.batchItems = items;
    this.showBatchItem(0);
    this.showingResult = true;
    try {
      await checkPreviewSwitching(this.getUIContext(), items, this.resultPager,
        (index: number) => this.selectThumbnail(index), () => this.resultIndex);
      hilog.info(0x0000, 'ArkCropCheck', 'PASS preview paging, thumbnail selection, image pixels and first/last bounds');
      await checkPreviewZoom(this.getUIContext(), this.zoom,
        (phase: PreviewPhase, points: PreviewPoint[]) => this.previewInput(phase, points),
        (index: number) => this.selectThumbnail(index), () => this.resultIndex);
      hilog.info(0x0000, 'ArkCropCheck', 'PASS preview zoom, pan, pinch handoff, restore and page reset');
    } finally {
      this.resetPreview();
      this.originalRatios = [];
      this.showingResult = false;
      this.batchItems = [];
      this.result = undefined;
      this.resultIndex = 0;
    }
  }

  private async edit(original: string = '', previous?: string[]): Promise<void> {
    if (this.working || this.host.current) {
      return;
    }
    this.notice = '';
    this.working = true;
    try {
      const multiple = !!previous || (!original && this.multi);
      const avatar = !multiple && this.avatar;
      const gridMode = avatar ? this.avatarGrid : this.grid;
      let editor: ArkCrop;
      if (multiple) {
        const photos = previous ?? (this.selectedPhotos.length > 0 ? this.selectedPhotos : await this.sampleSet());
        editor = ArkCrop.ofMany(photos).withAllowSkip(this.allowSkip);
      } else {
        editor = ArkCrop.of(original || this.source || await this.sample());
      }
      editor
        .withScaleEnabled(this.scaleEnabled)
        .withRotateEnabled(avatar ? this.avatarRotate : this.rotateEnabled)
        .withDoubleTapZoom(this.doubleTap)
        .withMaxScaleMultiplier(this.maxZoom)
        .withFreeStyleCropEnabled(this.freeStyle && !avatar)
        .withCropDragSmoothToCenter(this.recenter)
        .withShowCropGrid(gridMode !== 0, gridMode === 1)
        .withAnimationDuration(this.duration)
        .withMaxResultSize(this.maxEdge, this.maxEdge)
        .withFormat(this.png ? CropFormat.PNG : CropFormat.JPEG, this.quality);
      if (avatar) {
        editor.withCirclePreview().withCircleOutput(this.png);
      }
      const outcome = await editor.start(this.host);
      if (!outcome.cancelled && outcome.items.length > 0) {
        this.savedIndices = [];
        this.originalRatios = [];
        this.batchItems = multiple ? outcome.items : [];
        if (multiple) {
          this.showBatchItem(0);
        } else {
          this.result = outcome.result;
          this.saved = false;
        }
        this.showingResult = true;
      }
    } catch (error) {
      this.notice = '打开编辑器失败：' + (error as Error).message;
    } finally {
      this.working = false;
    }
  }

  private async saveToGallery(): Promise<void> {
    if (!this.result || this.working || this.saved) {
      return;
    }
    const selected = this.resultIndex;
    const outputUri = this.result.outputUri;
    this.working = true;
    try {
      const context = this.contextOfPage();
      const helper = photoAccessHelper.getPhotoAccessHelper(context);
      try {
        const request = photoAccessHelper.MediaAssetChangeRequest.createImageAssetRequest(context, outputUri);
        await helper.applyChanges(request);
        this.saved = this.resultIndex === selected;
        if (this.batchItems.length > 0) {
          this.savedIndices.push(selected);
        }
        this.notice = '';
      } finally {
        await helper.release();
      }
    } catch (err) {
      this.notice = '保存失败：' + (err as Error).message;
    } finally {
      this.working = false;
    }
  }

  private labelSize(bytes: number): string {
    return bytes >= 1048576 ? (bytes / 1048576).toFixed(2) + ' MB' : (bytes / 1024).toFixed(1) + ' KB';
  }

  @Builder
  private header() {
    Row({ space: 8 }) {
      Image($r('app.media.app_icon')).width(36).height(36).borderRadius(10)
      Text('ArkCrop').fontSize(26).fontWeight(FontWeight.Bold).fontColor(Color.White)
      Blank()
      if (!this.showingResult) {
        Button('导出自检').height(34).fontSize(13).fontColor(dim).backgroundColor(panel)
          .enabled(!this.working).onClick(() => { this.runCheck(); })
      }
      if (!this.showingResult && (this.result || this.batchItems.length > 0)) {
        Button('上次结果').height(34).fontSize(13).fontColor(mint).backgroundColor(panel).enabled(!this.working)
          .onClick(() => {
            this.notice = '';
            this.showingResult = true;
          })
      }
    }.width('100%').height(58)
  }

  @Builder
  private switchRow(title: string, checked: boolean, change: (checked: boolean) => void) {
    Row() {
      Text(title).fontColor('#D9E4E8').fontSize(14)
      Blank()
      Toggle({ type: ToggleType.Switch, isOn: checked })
        .selectedColor('#39886E').switchPointColor('#F6FFFA')
        .onChange((value: boolean) => change(value))
        .accessibilityText(title)
    }.width('100%').height(38)
  }

  @Builder
  private choiceRow(title: string, labels: string[], current: number, change: (index: number) => void) {
    Row({ space: 5 }) {
      Text(title).width(66).fontSize(14).fontColor('#D9E4E8')
      ForEach(labels, (item: string, i: number) => {
        Button(item).height(34).layoutWeight(1).padding(0).fontSize(13)
          .backgroundColor(current === i ? mint : '#2C3A40')
          .fontColor(current === i ? ink : '#DFE8EB')
          .onClick(() => change(i))
      }, (item: string) => item + current.toString())
    }.width('100%')
  }

  @Builder
  private interactions() {
    Column({ space: 10 }) {
      Row() {
        Text('手势与动画').fontSize(15).fontWeight(FontWeight.Medium).fontColor(Color.White)
        Blank()
        Text(this.expanded ? '收起  −' : '展开  ＋').fontSize(13).fontColor(mint)
      }.width('100%').height(34).onClick(() => { this.expanded = !this.expanded; })
      if (this.expanded) {
        Divider().color('#334249')
        this.switchRow('双指缩放', this.scaleEnabled, (on: boolean) => { this.scaleEnabled = on; })
        if (this.scaleEnabled) {
          this.switchRow('双击放大', this.doubleTap, (on: boolean) => { this.doubleTap = on; })
          this.choiceRow('放大上限', ['3×', '5×', '10×'], [3, 5, 10].indexOf(this.maxZoom),
            (i: number) => { this.maxZoom = [3, 5, 10][i]; })
        }
        this.switchRow('双指旋转', this.avatar ? this.avatarRotate : this.rotateEnabled, (on: boolean) => {
          if (this.avatar) {
            this.avatarRotate = on;
          } else {
            this.rotateEnabled = on;
          }
        })
        if (!this.avatar) {
          this.switchRow('自由裁剪框', this.freeStyle, (on: boolean) => { this.freeStyle = on; })
          if (this.freeStyle) {
            this.switchRow('拖动裁剪框后自动居中', this.recenter, (on: boolean) => { this.recenter = on; })
          }
        }
        this.choiceRow('九宫格', ['关闭', '操作时', '常显'], this.avatar ? this.avatarGrid : this.grid,
          (i: number) => {
            if (this.avatar) {
              this.avatarGrid = i;
            } else {
              this.grid = i;
            }
          })
        this.choiceRow('动画时长', ['关闭', '300 ms', '500 ms'], [0, 300, 500].indexOf(this.duration),
          (i: number) => { this.duration = [0, 300, 500][i]; })
      }
    }.width('100%').padding({ left: 16, right: 16, top: 8, bottom: this.expanded ? 18 : 8 })
      .backgroundColor(panel).borderRadius(18)
  }

  @Builder
  private startPanel() {
    Column({ space: 14 }) {
      Row({ space: 5 }) {
        ForEach(['单图裁剪', '圆形头像', '多图裁剪'], (label: string, index: number) => {
          Button(label).height(38).layoutWeight(1).fontSize(14).padding(0)
            .backgroundColor((this.multi ? 2 : (this.avatar ? 1 : 0)) === index ? mint : panel)
            .fontColor((this.multi ? 2 : (this.avatar ? 1 : 0)) === index ? ink : '#D9E4E8')
            .onClick(() => {
              this.multi = index === 2;
              this.avatar = index === 1;
              this.png = this.avatar;
              this.notice = '';
            })
        }, (label: string) => label)
      }.width('100%')
      if (this.multi) {
        Row({ space: 5 }) {
          if (this.selectedPhotos.length === 0) {
            ForEach(this.fixtures, (name: string) => {
              Image($rawfile(name)).height('100%').layoutWeight(1).objectFit(ImageFit.Cover)
            }, (name: string) => name)
          } else {
            ForEach(this.selectedPhotos.slice(0, 3), (uri: string) => {
              Image(uri).height('100%').layoutWeight(1).objectFit(ImageFit.Cover).sourceSize({ width: 640, height: 640 })
            }, (uri: string, i: number) => i.toString() + uri)
          }
        }.width('100%').aspectRatio(1.95).borderRadius(18).clip(true).onClick(() => this.edit())
        Row() {
          Button('从相册多选').height(38).fontSize(14).fontColor(mint).backgroundColor('#203934')
            .onClick(() => { this.choose(); })
          Blank()
          if (this.selectedPhotos.length > 0) {
            Text('已选 ' + this.selectedPhotos.length + ' 张  ·  恢复示例').fontColor(dim).fontSize(13).padding(6)
              .onClick(() => { this.selectedPhotos = []; this.notice = ''; })
          } else {
            Text('示例 3 张  ·  最多选 9 张').fontColor(dim).fontSize(12)
          }
        }.width('100%')
      } else {
        Stack({ alignContent: Alignment.BottomStart }) {
          Image(this.source || $rawfile('summit.svg')).width('100%').height('100%').objectFit(ImageFit.Contain)
          Text(this.source ? '相册图片' : '内置示例  ·  1800 × 1200')
            .fontColor('#FFFFFF').fontSize(12).backgroundColor('#99071015')
            .padding({ left: 10, right: 10, top: 6, bottom: 6 }).borderRadius(16)
            .margin({ left: 12, bottom: 12 })
        }.width('100%').aspectRatio(1.5).backgroundColor('#070D11').borderRadius(20).clip(true)
          .onClick(() => this.edit())

        Row() {
          Button('从相册选择').height(38).fontSize(14).fontColor(mint).backgroundColor('#203934')
            .onClick(() => { this.choose(); })
          Blank()
          if (this.source) {
            Text('恢复示例').fontColor(dim).fontSize(14).padding(8)
              .onClick(() => {
                this.source = '';
                this.notice = '';
              })
          } else {
            Text('点图也可开始裁剪').fontColor(dim).fontSize(12)
          }
        }.width('100%')
      }
      Column({ space: 14 }) {
        if (this.multi) {
          this.switchRow('允许跳选与保留原图', this.allowSkip, (on: boolean) => { this.allowSkip = on; })
        }
        this.choiceRow('格式', this.avatar ? ['方形 JPEG', '透明 PNG'] : ['JPEG', 'PNG'], this.png ? 1 : 0,
          (i: number) => { this.png = i === 1; })
        Row({ space: 5 }) {
          Text('最长边').width(66).fontColor('#D9E4E8').fontSize(14)
          ForEach(this.sizes, (edge: number) => {
            Button(edge.toString()).height(34).layoutWeight(1).padding(0).fontSize(13)
              .backgroundColor(this.maxEdge === edge ? mint : '#2C3A40')
              .fontColor(this.maxEdge === edge ? ink : '#DFE8EB')
              .onClick(() => { this.maxEdge = edge; })
          }, (edge: number) => edge.toString())
        }.width('100%')
        if (!this.png) {
          Row() {
            Text('质量').fontColor('#D9E4E8').fontSize(14).width(56)
            Slider({ value: this.quality, min: 1, max: 100, step: 1 })
              .layoutWeight(1).blockColor('#F4FCFC').trackColor('#475960').selectedColor(mint)
              .blockSize({ width: 16, height: 16 })
              .onChange((value: number) => { this.quality = value; })
            Text(this.quality.toString()).width(31).fontColor(mint).fontSize(14).textAlign(TextAlign.End)
          }.height(32).width('100%')
        }
        Text(this.multi ? (this.allowSkip ? '点缩略图切换，完成时按顺序导出。未编辑的图片按默认构图导出。' :
          '按顺序逐张确认，查看全部图片后统一导出。') :
          this.avatar ? (this.png ? '圆外保留透明像素，导出后可查看棋盘格。' : '圆形预览，导出完整的正方形图片。') :
          (this.freeStyle ? (this.scaleEnabled && this.doubleTap ? '边角可调裁剪框，双击可快速放大。' : '拖动边角可调整裁剪框。') : '裁剪框比例可切换，边角已锁定。'))
          .width('100%').fontColor(dim).fontSize(12)
      }.padding(16).width('100%').backgroundColor(panel).borderRadius(20)
      this.interactions()
      Button(this.multi ? '开始裁剪  ·  ' + (this.selectedPhotos.length || 3) + ' 张' : '开始裁剪').height(52).width('100%').fontSize(17).fontWeight(FontWeight.Medium)
        .backgroundColor(mint).fontColor(ink).onClick(() => { this.edit(); })
    }.width('100%').enabled(!this.working)
  }

  @Builder
  private outputPanel() {
    // Read @State here so switching between two cropped items updates the same branch.
    if (this.result) {
      Column({ space: 16 }) {
        if (this.batchItems.length === 0) {
          Stack() {
            AlphaGrid()
            Image(this.result.outputUri).width('100%').height('100%').objectFit(ImageFit.Contain)
          }.width('100%').aspectRatio(1).clip(true).borderRadius(18)
        }
        Column({ space: 8 }) {
          Text(this.saved ? '已保存到图库' : '裁剪结果').fontSize(20).fontWeight(FontWeight.Medium).fontColor(mint)
          Text(this.result.width + ' × ' + this.result.height + ' px    ·    ' + (this.result.format === CropFormat.PNG ? 'PNG' : 'JPEG') +
            '    ·    ' + this.labelSize(this.result.sizeBytes))
            .fontSize(15).fontColor('#F0F5F7')
          Text(this.result.outputPath).fontColor(dim).fontSize(12).copyOption(CopyOptions.LocalDevice).lineHeight(18)
        }.width('100%').alignItems(HorizontalAlign.Start).padding(16).backgroundColor(panel).borderRadius(18)
        if (!this.saved) {
          SaveButton({ icon: SaveIconStyle.FULL_FILLED, text: SaveDescription.SAVE_TO_GALLERY,
            buttonType: ButtonType.Capsule })
            .backgroundColor(mint).fontColor(ink).iconColor(ink).height(48).width('100%')
            .onClick((_event: ClickEvent, result: SaveButtonOnClickResult) => {
              if (result === SaveButtonOnClickResult.SUCCESS) {
                this.saveToGallery();
              } else {
                this.notice = '未授权保存，裁剪结果仍在应用缓存中。';
              }
            })
        }
        this.resultButtons()
      }.width('100%').enabled(!this.working)
    }
  }

  @Builder
  private resultButtons() {
    Row({ space: 12 }) {
      Button('返回设置').layoutWeight(1).fontColor('#ECF2F4').backgroundColor(panel)
        .onClick(() => {
          this.notice = '';
          this.resetPreview();
          this.showingResult = false;
        })
      Button(this.batchItems.length ? '重裁这组' : '重裁原图').layoutWeight(1)
        .fontColor(mint).backgroundColor('#203934')
        .onClick(() => {
          if (this.batchItems.length) {
            this.edit('', this.batchItems.map((item: CropItemResult) => item.sourceUri));
          } else if (this.result) {
            this.edit(this.result.sourceUri);
          }
        })
    }.width('100%')
  }

  @Builder
  private batchPreview() {
    Swiper(this.resultPager) {
      ForEach(this.batchItems, (item: CropItemResult, n: number) => {
        Stack() {
          // Keep the current image and its immediate neighbors ready for dragging.
          if (Math.abs(n - this.resultIndex) <= 1) {
            if (item.result) {
              AlphaGrid()
            }
            Image(item.outputUri).width('100%').height('100%').objectFit(ImageFit.Contain)
              .draggable(false).autoResize(n !== this.resultIndex || !item.result)
              .interpolation(ImageInterpolation.High)
              .onComplete((event) => {
                if (!item.result && event && event.width > 0 && event.height > 0 &&
                  this.batchItems[n]?.outputUri === item.outputUri) {
                  this.originalRatios[n] = event.width / event.height;
                  if (n === this.resultIndex) {
                    this.updatePreviewBounds();
                  }
                }
              })
              .scale({ x: n === this.resultIndex ? this.previewPose.scale : 1,
                y: n === this.resultIndex ? this.previewPose.scale : 1 })
              .translate({ x: n === this.resultIndex ? this.previewPose.x : 0,
                y: n === this.resultIndex ? this.previewPose.y : 0 })
          }
        }.width('100%').height('100%').clip(true).backgroundColor('#0B1216')
      }, (item: CropItemResult, n: number) => n.toString() + ':' + item.outputUri)
    }
    .id('arkcrop-result-preview')
    .width('100%').aspectRatio(1).clip(true).borderRadius(18)
    .index(this.resultIndex).vertical(false).loop(false).indicator(false).duration(240)
    .disableSwipe(this.batchItems.length < 2 || this.previewPose.scale > 1)
    .onAreaChange((_old: Area, area: Area) => {
      this.previewWidth = Number(area.width);
      this.previewHeight = Number(area.height);
      this.updatePreviewBounds();
    })
    .onTouch((event: TouchEvent) => this.previewTouch(event))
    .onGestureJudgeBegin((_info: GestureInfo, event: BaseGestureEvent) =>
      (this.zoom.ownsTouch || this.zoom.pose.scale > 1 || event.fingerList.length > 1) ?
        GestureJudgeResult.REJECT : GestureJudgeResult.CONTINUE)
    .onGestureSwipe(() => this.zoom.pageDrag())
    .onChange((n: number) => this.onPageChanged(n))
  }

  @Builder
  private batchPanel() {
    Column({ space: 12 }) {
      Row() {
        Text('本次结果').fontColor(Color.White).fontSize(18).fontWeight(FontWeight.Medium)
        Blank()
        if (this.previewPose.scale > 1) {
          Button(this.previewPose.scale.toFixed(1) + '× · 还原').height(32).backgroundColor('#203934')
            .fontSize(13).fontColor(mint).margin({ right: 12 }).onClick(() => this.resetPreview(true))
        } else {
          Text('双击或双指缩放').fontSize(12).fontColor(dim).margin({ right: 12 })
        }
        Text((this.resultIndex + 1) + ' / ' + this.batchItems.length).fontColor(mint).fontSize(15)
      }.width('100%').height(34)
      List({ space: 8, scroller: this.resultStrip, initialIndex: this.resultIndex }) {
        ForEach(this.batchItems, (item: CropItemResult, n: number) => {
          ListItem() {
            Stack({ alignContent: Alignment.BottomStart }) {
              Image(item.outputUri).width('100%').height('100%').objectFit(ImageFit.Cover)
                .sourceSize({ width: 170, height: 170 })
              Text((n + 1).toString() + (item.result ? '' : ' 原图')).fontColor(Color.White).fontSize(11)
                .backgroundColor('#AB071215').padding(4)
              if (this.resultIndex === n) {
                Column().width('100%').height('100%').border({ width: 2.5, color: mint, radius: 10 })
                  .id('arkcrop-selected-' + n).hitTestBehavior(HitTestMode.None)
              }
            }.width(62).height(62).clip(true).borderRadius(10)
              .accessibilityText('第 ' + (n + 1) + ' 张' + (this.resultIndex === n ? '，当前选中' : ''))
              .onClick(() => this.selectThumbnail(n))
          }
        }, (item: CropItemResult, n: number) => n.toString() + item.outputUri)
      }.id('arkcrop-result-strip').width('100%').height(64).listDirection(Axis.Horizontal).scrollBar(BarState.Off)
      this.batchPreview()
      if (this.result) {
        this.outputPanel()
      } else {
        Text('已保留原图，没有生成新文件').fontColor(dim).fontSize(14)
        this.resultButtons()
      }
    }.width('100%').enabled(!this.working)
  }

  build() {
    if (this.host.current) {
      CropEditor({ host: this.host })
    } else {
      Scroll() {
        Column({ space: 12 }) {
          this.header()
          if (this.notice) {
            Text(this.notice).fontColor(this.notice.includes('失败') ? '#FFB9AC' : mint)
              .fontSize(14).width('100%').lineHeight(20)
          }
          if (this.showingResult && this.batchItems.length > 0) {
            this.batchPanel()
          } else if (this.showingResult && this.result) {
            this.outputPanel()
          } else {
            this.startPanel()
          }
        }.width('100%').constraintSize({ maxWidth: 560 })
          .padding({ left: 20, right: 20, top: 8, bottom: 24 })
      }.width('100%').height('100%').align(Alignment.Top).backgroundColor('#101619')
        .onGestureJudgeBegin(() => this.zoom.ownsTouch ? GestureJudgeResult.REJECT : GestureJudgeResult.CONTINUE)
    }
  }
}
