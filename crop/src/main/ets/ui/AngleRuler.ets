// One tick per degree. Drag the scale under the fixed index to straighten the photo.
@Component
export struct AngleRuler {
  @Prop @Watch('draw') value: number = 0;
  onAdjust: (value: number, finished: boolean) => void = () => {};
  private canvas: CanvasRenderingContext2D = new CanvasRenderingContext2D(new RenderingContextSettings(true));
  private ready: boolean = false;
  private start: number = 0;
  private last: number = 0;
  private spacing: number = 7;

  private draw(): void {
    if (!this.ready) {
      return;
    }
    const c = this.canvas;
    const w = c.width;
    const mid = w / 2;
    c.clearRect(0, 0, w, c.height);
    c.textAlign = 'center';
    c.font = '10vp sans-serif';
    for (let n = -45; n <= 45; n++) {
      const x = mid + (n - this.value) * this.spacing;
      if (x < 0 || x > w) {
        continue;
      }
      const major = n % 5 === 0;
      c.fillStyle = n === 0 ? '#94E9C8' : (major ? '#C2D0D5' : '#667B84');
      c.fillRect(x - 0.5, major ? 9 : 16, 1, major ? 15 : 8);
      if (n % 10 === 0 || Math.abs(n) === 45) {
        c.fillText(n.toString(), x, 37);
      }
    }
    c.fillStyle = '#94E9C8';
    c.fillRect(mid - 1, 5, 2, 21);
    c.beginPath();
    c.moveTo(mid - 4, 2);
    c.lineTo(mid + 4, 2);
    c.lineTo(mid, 8);
    c.closePath();
    c.fill();
  }

  private adjust(offset: number, done: boolean): void {
    const angle = Math.min(45, Math.max(-45, this.start - offset / this.spacing));
    this.last = Math.abs(angle) < 0.35 ? 0 : Math.round(angle * 10) / 10;
    this.onAdjust(this.last, done);
  }

  build() {
    Canvas(this.canvas).width('100%').height(44)
      .onReady(() => {
        this.ready = true;
        this.draw();
      })
      .onAreaChange(() => this.draw())
      .gesture(PanGesture({ direction: PanDirection.Horizontal, distance: 1 })
        .onActionStart(() => {
          this.start = this.value;
          this.last = this.value;
        })
        .onActionUpdate((e: GestureEvent) => this.adjust(e.offsetX, false))
        .onActionEnd((e: GestureEvent) => this.adjust(e.offsetX, true))
        .onActionCancel(() => this.onAdjust(this.last, true)))
      .accessibilityText('滑动微调角度，当前 ' + this.value.toFixed(1) + ' 度')
  }
}
