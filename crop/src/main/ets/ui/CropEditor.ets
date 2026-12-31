import { fileUri } from '@kit.CoreFileKit';
import { AngleRuler } from './AngleRuler';
import { CropHost } from '../ArkCrop';
import { CropController } from '../CropController';
import { CropView } from './CropView';
import { CropFormat } from '../core/CropModel';

interface RatioChoice {
  label: string;
  value: number;
}

const choices: RatioChoice[] = [
  { label: '自由', value: 0 }, { label: '原比例', value: -1 }, { label: '1:1', value: 1 },
  { label: '4:3', value: 4 / 3 }, { label: '16:9', value: 16 / 9 }, { label: '9:16', value: 9 / 16 }
];

@Component
export struct CropEditor {
  host: CropHost = new CropHost();
  private controller?: CropController;
  @State private loaded: boolean = false;
  @State private exporting: boolean = false;
  @State private errorMessage: string = '';
  @State private ratio: number = 0;
  @State private info: string = '';
  @State private fine: number = 0;
  @State private selected: number = 0;
  @State private skipped: boolean = false;
  @State private progress: string = '';
  @State private badges: string[] = [];
  @State private previous: number = -1;
  @State private next: number = -1;
  @State private readyToFinish: boolean = false;
  private thumbnails: string[] = [];
  private strip: Scroller = new Scroller();
  private rightAngle: number = 0;
  private mounted: boolean = false;

  aboutToAppear(): void {
    this.mounted = true;
    const batch = this.host.batch;
    if (batch) {
      this.thumbnails = batch.sources.map((uri: string) => uri.startsWith('/') ? fileUri.getUriFromPath(uri) : uri);
      batch.onSelectionChange = () => this.activate();
    }
    this.activate();
  }

  private activate(): void {
    const batch = this.host.batch;
    this.loaded = false;
    this.errorMessage = '';
    this.rightAngle = 0;
    if (batch) {
      this.host.current = batch.current;
      this.selected = batch.index;
      this.refreshStrip();
    }
    this.controller = this.host.current;
    if (!this.skipped) {
      this.load();
    }
  }

  private refreshStrip(): void {
    const batch = this.host.batch;
    if (!batch) {
      return;
    }
    this.previous = batch.neighbor(-1);
    this.next = batch.neighbor(1);
    this.skipped = batch.isSkipped(this.selected);
    this.readyToFinish = batch.canFinish();
    this.badges = this.thumbnails.map((_uri: string, n: number) => {
      if (batch.isPassthrough(n) || batch.isSkipped(n)) {
        return '原图';
      }
      return batch.visited(n) ? '✓' : '';
    });
  }

  private select(n: number): void {
    const batch = this.host.batch;
    if (!batch || this.exporting || n < 0) {
      return;
    }
    if (!batch.canSelect(n)) {
      this.errorMessage = batch.isPassthrough(n) ? '该项会保留原文件' : '请按顺序逐张裁剪';
      return;
    }
    batch.select(n);
    this.strip.scrollToIndex(n, true, ScrollAlign.CENTER);
  }

  private toggleSkip(): void {
    const batch = this.host.batch;
    if (!batch || this.exporting) {
      return;
    }
    batch.setSkipped(!this.skipped);
    this.select(this.selected);
  }

  aboutToDisappear(): void {
    this.mounted = false;
    if (this.controller && this.host.current === this.controller) {
      this.host.complete();
    }
  }

  private async load(): Promise<void> {
    const controller = this.controller;
    if (!controller) {
      this.errorMessage = '没有待编辑的图片';
      return;
    }
    try {
      const batch = this.host.batch;
      if (batch) {
        await batch.load();
      } else {
        await controller.load();
      }
      if (this.mounted && this.host.current === controller) {
        this.loaded = true;
        this.refreshStrip();
        this.changed();
      }
    } catch (err) {
      if (this.mounted && this.host.current === controller) {
        this.errorMessage = '无法打开图片。' + ((err as Error).message ?? '');
      }
    }
  }

  private changed(): void {
    const controller = this.controller;
    const interaction = controller?.interaction;
    if (controller && interaction) {
      this.ratio = interaction.ratio;
      const angle = interaction.frame.degrees;
      // Keep the ruler on the same side at exactly ±45°.
      if (Math.abs(angle - this.rightAngle) > 45) {
        this.rightAngle = 90 * Math.round(angle / 90);
      }
      this.fine = Math.round((angle - this.rightAngle) * 10) / 10;
      const size = controller.outputSize();
      this.info = size.width + ' × ' + size.height + ' px   ·   ' +
        (controller.options.format === CropFormat.PNG ? 'PNG' : 'JPEG');
    }
  }

  private edit(change: () => void, update: boolean = true): void {
    try {
      change();
      this.errorMessage = '';
    } catch (_) {
      this.errorMessage = '图片边长不足，请重置或更换裁剪比例。';
      this.changed();
      return;
    }
    if (update) {
      this.changed();
    }
  }

  private adjust(value: number, done: boolean): void {
    this.edit(() => {
      this.fine = value;
      this.controller?.rotateTo(this.rightAngle + value, done);
    }, done);
  }

  private async finishEdit(): Promise<void> {
    const controller = this.controller;
    if (!controller || (!this.loaded && !this.skipped) || this.exporting) {
      return;
    }
    this.exporting = true;
    this.host.busy = true;
    this.errorMessage = '';
    try {
      const context = this.getUIContext().getHostContext();
      if (!context) {
        throw new Error('当前应用窗口已关闭');
      }
      const batch = this.host.batch;
      if (batch) {
        const items = await batch.exportAll(context.cacheDir, (position: number, total: number) => {
          if (this.mounted) {
            this.progress = '正在导出  ' + position + ' / ' + total;
          }
        });
        if (this.mounted && this.host.batch === batch) {
          this.host.complete(undefined, items);
        }
        return;
      }
      const result = await controller.exportImage(context.cacheDir);
      if (this.mounted && this.host.current === controller) {
        this.host.complete(result);
      }
    } catch (err) {
      if (this.mounted && this.host.current === controller) {
        this.host.busy = false;
        this.exporting = false;
        this.progress = '';
        const failed = this.host.batch?.failedIndex ?? -1;
        if (failed >= 0 && failed !== this.selected) {
          this.select(failed);
        }
        this.errorMessage = ((err as Error).message ?? '导出失败') + ' 请重试。';
      }
    }
  }

  @Builder
  private tools() {
    Column({ space: 4 }) {
      Text(this.info)
        .fontColor('#BBC7CD').fontSize(12).height(22)
      if (this.controller && this.controller.options.ratio <= 0) {
        Row({ space: 2 }) {
          ForEach(this.controller.controls.freeStyleCropEnabled ? choices : choices.slice(1), (option: RatioChoice) => {
            Button(option.label, { type: ButtonType.Capsule })
              .height(34).layoutWeight(1).fontSize(13).padding(0)
              .fontColor(this.ratio === option.value ? '#0B3027' : '#DFE7EC')
              .backgroundColor(this.ratio === option.value ? '#94E9C8' : '#232D32')
              .onClick(() => {
                this.edit(() => { this.controller?.setRatio(option.value); });
              })
          }, (option: RatioChoice) => option.label)
        }.width('100%')
      }
      if (!this.controller?.options.circlePreview || this.controller?.controls.rotateEnabled) {
        Row({ space: 8 }) {
          Text('微调').fontSize(13).fontColor('#BBC7CD')
          AngleRuler({ value: this.fine, onAdjust: (value: number, done: boolean) => this.adjust(value, done) })
            .layoutWeight(1)
          Text(this.fine.toFixed(1) + '°').fontSize(14).fontColor('#94E9C8').width(54).height(44)
            .textAlign(TextAlign.End).onClick(() => this.adjust(0, true))
            .accessibilityText('点按归零')
        }.height(46).width('100%')
      } else {
        Text(this.controller?.controls.scaleEnabled ? '拖动调整位置，双指缩放' : '拖动调整位置')
          .fontColor('#BBC7CD').fontSize(13).height(32)
      }
      Row({ space: 12 }) {
        if (!this.controller?.options.circlePreview || this.controller?.controls.rotateEnabled) {
          Button('旋转 90°').layoutWeight(1).fontSize(14).height(38).backgroundColor('#263139').fontColor('#EEF4F4')
            .onClick(() => {
              this.edit(() => { this.controller?.rotate90(); });
            })
        }
        Button('重置').layoutWeight(1).fontSize(14).height(38).backgroundColor('#263139').fontColor('#EEF4F4')
          .onClick(() => {
            this.edit(() => { this.controller?.reset(); });
          })
      }.width('100%')
    }.width('100%').padding({ left: 14, right: 14, bottom: 12 })
  }

  @Builder
  private gallery() {
    Column({ space: 4 }) {
      List({ space: 8, scroller: this.strip }) {
        ForEach(this.thumbnails, (uri: string, n: number) => {
          ListItem() {
            Stack({ alignContent: Alignment.BottomStart }) {
              if (!this.host.batch?.isPassthrough(n)) {
                Image(uri).width('100%').height('100%').objectFit(ImageFit.Cover)
                  .sourceSize({ width: 160, height: 160 })
                  .opacity(this.badges[n] === '原图' ? 0.45 : 1)
              }
              Text((n + 1).toString() + ' ' + (this.badges[n] ?? ''))
                .fontSize(11).fontWeight(FontWeight.Medium).fontColor('#F7FFFF')
                .padding({ left: 4, right: 4, top: 2, bottom: 2 }).backgroundColor('#AA0B171B').borderRadius(5)
            }.width(54).height(54).backgroundColor('#263139').borderRadius(9).clip(true)
              .border({ width: this.selected === n ? 2.5 : 0, color: '#94E9C8', radius: 9 })
              .onClick(() => { if (this.selected !== n) { this.select(n); } })
              .accessibilityText('第 ' + (n + 1) + ' 张' + (this.selected === n ? '，当前选中' : ''))
          }
        }, (_uri: string, n: number) => n.toString())
      }.height(56).width('100%').listDirection(Axis.Horizontal).scrollBar(BarState.Off)
      Row({ space: 8 }) {
        Button('上一张').height(32).layoutWeight(1).padding(0).fontSize(13)
          .backgroundColor('#232D32').fontColor('#DFE7EC').enabled(this.previous >= 0)
          .onClick(() => this.select(this.previous))
        if (this.host.batch?.allowSkip) {
          Button(this.skipped ? '恢复裁剪' : '保留原图').height(32).layoutWeight(1).padding(0).fontSize(13)
            .backgroundColor('#203934').fontColor('#94E9C8').onClick(() => this.toggleSkip())
        } else {
          Text('逐张裁剪').layoutWeight(1).fontSize(13).textAlign(TextAlign.Center).fontColor('#BBC7CD')
        }
        Button('下一张').height(32).layoutWeight(1).padding(0).fontSize(13)
          .backgroundColor('#232D32').fontColor('#DFE7EC')
          .enabled(this.next >= 0 && (this.loaded || !!this.host.batch?.allowSkip))
          .onClick(() => this.select(this.next))
      }.width('100%')
    }.width('100%').padding({ left: 14, right: 14, top: 8, bottom: 10 })
      .backgroundColor('#151D21').enabled(!this.exporting)
  }

  build() {
    Column() {
      Row() {
        Button('取消', { type: ButtonType.Capsule }).width(70).height(36).fontSize(15)
          .fontColor('#EAF2F4').backgroundColor(Color.Transparent).enabled(!this.exporting || !!this.host.batch)
          .onClick(() => { this.host.cancel(); })
        Text(this.host.batch ? ('多图裁剪  ' + (this.selected + 1) + ' / ' + this.thumbnails.length) :
          (this.controller?.options.circlePreview ? '裁剪头像' : '裁剪图片'))
          .fontColor(Color.White).fontWeight(FontWeight.Medium).fontSize(17)
          .layoutWeight(1).textAlign(TextAlign.Center)
        Button(this.exporting ? '导出中' : (this.host.batch && !this.readyToFinish ? '下一张' : '完成'))
          .width(70).height(36).padding(0).fontSize(15).fontColor('#063426').backgroundColor('#94E9C8')
          .enabled((this.loaded || this.skipped) && !this.exporting)
          .onClick(() => {
            if (this.host.batch && !this.readyToFinish) {
              this.select(this.next);
            } else {
              this.finishEdit();
            }
          })
      }.width('100%').height(56).padding({ left: 10, right: 10 })
      Stack() {
        if (this.skipped) {
          Image(this.thumbnails[this.selected]).width('100%').height('100%').objectFit(ImageFit.Contain)
            .sourceSize({ width: 980, height: 980 }).opacity(0.55)
          Text('已保留原图').fontSize(15).fontColor('#FFFFFF').backgroundColor('#B30B171B').borderRadius(20)
            .padding({ left: 18, right: 18, top: 9, bottom: 9 })
        } else if (this.loaded && this.controller) {
          ForEach([this.selected], (_index: number) => {
            CropView({ controller: this.controller, onChange: () => this.changed() })
          }, (index: number) => index.toString())
        } else if (!this.errorMessage) {
          Column({ space: 10 }) {
            LoadingProgress().width(40).height(40).color('#94E9C8')
            Text('正在读取图片…').fontSize(14).fontColor('#D2DCDF')
          }
        }
        if (this.exporting) {
          Column({ space: 8 }) {
            LoadingProgress().width(38).height(38).color('#94E9C8')
            Text(this.progress || '正在导出').fontSize(14).fontColor('#FFFFFF')
          }.padding(20).borderRadius(18).backgroundColor('#DC0B171B')
        }
      }.id('arkcrop-editor-viewport').width('100%').layoutWeight(1).enabled(!this.exporting)
      if (this.errorMessage) {
        Row({ space: 8 }) {
          Text(this.errorMessage).layoutWeight(1).fontSize(13).maxLines(3).fontColor('#FFB4AC')
          if (this.host.batch && !this.loaded) {
            Button('重试').fontSize(13).height(32).onClick(() => this.select(this.selected))
          }
        }.padding(8).width('100%')
      }
      if (this.loaded && !this.skipped) {
        Column() { this.tools() }.enabled(!this.exporting)
      }
      if (this.host.batch) {
        this.gallery()
      }
    }.width('100%').height('100%').backgroundColor('#101619')
  }
}
