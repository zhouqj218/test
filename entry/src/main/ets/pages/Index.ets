import { common, Want } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';

// ============================================================================
// PureDial 智能手表表盘（圆形 · 深色科技风）
// ----------------------------------------------------------------------------
// 分层结构（Stack 绝对定位布局 + zIndex 控制层级，自下而上）：
//   zIndex 1   —— 外部表圈（Canvas：网格线 / 双环 / 刻度 / 数字 05-60 / 12 个应用功能文字环）
//   zIndex 2   —— 顶部区域（电量、星期、邮件日期、大字体发光时间）
//   zIndex 3   —— 中部左侧天气圆盘 / 中部右侧运动圆盘
//   zIndex 4   —— 底部数据区（步数 / 热量 / 心率区：双半圆仪表 + BPM + ECG 心电图）
//   zIndex 20+ —— 指针层（时针 / 分针 / 秒针 / 中心轴帽，叠加在最上层，触摸透传）
// ----------------------------------------------------------------------------
// 应用文字环支持点击：命中扇区后高亮对应文字，并通过 startAbility(Want)
// 拉起对应应用；目标未安装 / 未配置 / 无权限时弹出 Toast 提示。
// ============================================================================

// ===================== 主题配置区（修改此处即可切换主题色） =====================
const THEME_COLOR = '#4A90E2';       // 主色（亮蓝）
const TEXT_COLOR_MAIN = '#FFFFFF';   // 主文本色
const TEXT_COLOR_SUB = '#A0A0A0';    // 副文本色
const BACKGROUND_COLOR = '#0F1724';  // 背景色
const PANEL_BG = '#1E4A90E2';        // 圆形仪表盘底色（主题色低透明度）
const PANEL_BORDER = '#664A90E2';    // 圆形仪表盘描边（主题色中透明度）
const HEART_COLOR = '#FF3B5C';       // 心率红（爱心 / ECG 波形）

// ===================== 指针参数（模拟数据，可按需调整） =====================
const HOUR_HAND_LEN = 78;            // 时针长度
const MINUTE_HAND_LEN = 108;         // 分针长度
const SECOND_HAND_LEN = 125;         // 秒针长度（指向刻度环）
const SECOND_HAND_TAIL = 15;         // 秒针反向尾部长度

// 心形图标路径（20 x 18 视口）
const HEART_PATH_CMDS = 'M10 17 C10 17 1.5 11 1.5 6 C1.5 3 3.5 1.2 5.8 1.2 ' +
  'C7.5 1.2 9 2.4 10 3.8 C11 2.4 12.5 1.2 14.2 1.2 C16.5 1.2 18.5 3 18.5 6 ' +
  'C18.5 11 10 17 10 17 Z';

// 星期名称表
const WEEKDAY_NAMES: string[] = ['星期日', '星期一', '星期二', '星期三', '星期四', '星期五', '星期六'];

// ===================== 应用文字环点击跳转配置 =====================
// 单个应用的跳转信息（显式 Want：bundleName + abilityName）
interface FaceAppLaunchInfo {
  name: string;        // 环上显示的应用名
  bundleName: string;  // 目标应用包名（真机上通过 hdc shell bm dump -a 查询后填写）
  abilityName: string; // 目标 Ability 名称（多数为入口 UIAbility；留空表示未配置）
}

// 12 个应用，顺序与表盘文字环一致（顺时针，从 12~1 点方向开始）
// 注意：系统应用（闹钟/秒表/锻炼等）的 bundleName 由各厂商定义，且目标 Ability
// 需 exported 才能被三方应用拉起；未配置时点击仅提示，不会崩溃。
// 示例（拉起本应用自身，可用于验证链路）：
//   { name: '示例', bundleName: 'com.example.puredial', abilityName: 'EntryAbility' }
const FACE_APPS: FaceAppLaunchInfo[] = [
  { name: '闹钟', bundleName: '', abilityName: '' },
  { name: '音乐', bundleName: '', abilityName: '' },
  { name: '支付宝', bundleName: '', abilityName: '' },
  { name: '锻炼', bundleName: '', abilityName: '' },
  { name: '距离', bundleName: '', abilityName: '' },
  { name: '秒表', bundleName: '', abilityName: '' },
  { name: '通话记录', bundleName: '', abilityName: '' },
  { name: '联系人', bundleName: '', abilityName: '' },
  { name: '睡眠', bundleName: '', abilityName: '' },
  { name: '呼吸训练', bundleName: '', abilityName: '' },
  { name: '指南针', bundleName: '', abilityName: '' },
  { name: '计时器', bundleName: '', abilityName: '' }
];

@Entry
@Component
struct Index {
  // ===================== 模拟数据区 =====================
  // 模拟时间：2026-12-01 20:28:05（星期二）
  // 秒针指向 30°（约 1 点方向）、时针 254°（约 8 点偏下）、分针 168°（约 5 点半方向）
  // 如需使用真实时间，将此处替换为 new Date() 即可
  private mockTime: Date = new Date(2026, 11, 1, 20, 28, 5);
  private tickTimerId: number = -1;

  // 当前点击选中的应用环下标（-1 表示无高亮，仅用于 Canvas 重绘，不驱动 build）
  private selectedAppIndex: number = -1;

  // 指针角度与顶部文本（由 refreshClock 周期刷新）
  @State hourAngle: number = 254;
  @State minuteAngle: number = 168;
  @State secondAngle: number = 30;
  @State timeText: string = '20:28';
  @State weekdayText: string = '星期二';
  @State dateText: string = '12-01';

  // ===================== Canvas 绘制上下文 =====================
  private bezelSettings: RenderingContextSettings = new RenderingContextSettings(true);
  private bezelContext: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.bezelSettings);
  private gaugeLeftSettings: RenderingContextSettings = new RenderingContextSettings(true);
  private gaugeLeftContext: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.gaugeLeftSettings);
  private gaugeRightSettings: RenderingContextSettings = new RenderingContextSettings(true);
  private gaugeRightContext: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.gaugeRightSettings);
  private ecgSettings: RenderingContextSettings = new RenderingContextSettings(true);
  private ecgContext: CanvasRenderingContext2D = new CanvasRenderingContext2D(this.ecgSettings);

  // ===================== 生命周期 =====================
  aboutToAppear(): void {
    this.refreshClock();
    // 每秒推进模拟时间，驱动秒针 / 文本刷新
    this.tickTimerId = setInterval(() => {
      this.mockTime = new Date(this.mockTime.getTime() + 1000);
      this.refreshClock();
    }, 1000);
  }

  aboutToDisappear(): void {
    if (this.tickTimerId >= 0) {
      clearInterval(this.tickTimerId);
      this.tickTimerId = -1;
    }
  }

  // 由模拟时间计算指针角度与顶部文本
  private refreshClock(): void {
    const d = this.mockTime;
    const hours = d.getHours();
    const minutes = d.getMinutes();
    const seconds = d.getSeconds();
    this.hourAngle = (hours % 12) * 30 + minutes * 0.5;
    this.minuteAngle = minutes * 6 + seconds * 0.1;
    this.secondAngle = seconds * 6;
    this.timeText = this.pad2(hours) + ':' + this.pad2(minutes);
    this.weekdayText = WEEKDAY_NAMES[d.getDay()];
    this.dateText = this.pad2(d.getMonth() + 1) + '-' + this.pad2(d.getDate());
  }

  private pad2(n: number): string {
    return n < 10 ? '0' + n.toString() : n.toString();
  }

  // ===================== 应用文字环：点击命中检测 =====================
  // 将 Canvas 点击坐标换算为表盘角度/半径，命中外圈应用环扇区时触发对应应用
  private onFaceClick(x: number, y: number): void {
    const w = this.bezelContext.width;
    const h = this.bezelContext.height;
    if (w <= 0 || h <= 0) {
      return; // Canvas 尚未就绪
    }
    const cx = w / 2;
    const cy = h / 2;
    const dx = x - cx;
    const dy = y - cy;
    const dist = Math.sqrt(dx * dx + dy * dy);
    const outerR = Math.min(w, h) / 2 - 2;
    const innerR = outerR - 45; // 命中带：应用环 + 数字刻度区域（放宽点击热区）
    if (dist < innerR || dist > outerR) {
      return; // 中心内容区不响应应用环点击
    }
    // 相对 12 点方向的顺时针角度，归一化到 [0, 360)
    let deg = Math.atan2(dx, -dy) * 180 / Math.PI;
    if (deg < 0) {
      deg += 360;
    }
    // 第 k 个应用位于 15° + 30° * k，其扇区为 [30k, 30k + 30)
    const index = Math.floor(deg / 30) % 12;
    if (index < 0 || index >= FACE_APPS.length) {
      return;
    }
    // 高亮命中项并重绘，2 秒后自动取消高亮
    this.selectedAppIndex = index;
    this.drawBezel();
    setTimeout(() => {
      this.selectedAppIndex = -1;
      this.drawBezel();
    }, 2000);
    this.launchFaceApp(FACE_APPS[index]);
  }

  // ===================== 应用文字环：拉起目标应用 =====================
  private launchFaceApp(appInfo: FaceAppLaunchInfo): void {
    if (appInfo.bundleName === '' || appInfo.abilityName === '') {
      this.showToast('「' + appInfo.name + '」跳转未配置');
      return;
    }
    const want: Want = {
      bundleName: appInfo.bundleName,
      abilityName: appInfo.abilityName
    };
    const abilityContext = getContext(this) as common.UIAbilityContext;
    abilityContext.startAbility(want).then(() => {
      this.showToast('正在打开「' + appInfo.name + '」');
    }).catch((error: BusinessError) => {
      // 常见失败：目标应用未安装、目标 Ability 未导出（exported = false）、无权限
      this.showToast('「' + appInfo.name + '」启动失败，可能未安装或无权限');
    });
  }

  // 轻提示（表盘底部 Toast）
  private showToast(message: string): void {
    this.getUIContext().getPromptAction().showToast({
      message: message,
      duration: 2000,
      bottom: '35%'
    });
  }

  // ===================== 1. 外部表圈绘制（含功能文字） =====================
  private drawBezel(): void {
    const ctx = this.bezelContext;
    const w = ctx.width;
    const h = ctx.height;
    const cx = w / 2;
    const cy = h / 2;
    const r = Math.min(w, h) / 2 - 2;
    ctx.clearRect(0, 0, w, h);

    // --- 科技风网格线（替代机械齿轮纹理的背景装饰） ---
    ctx.strokeStyle = 'rgba(74, 144, 226, 0.07)';
    ctx.lineWidth = 1;
    const gridStep = w / 10;
    for (let gx = gridStep; gx < w; gx += gridStep) {
      ctx.beginPath();
      ctx.moveTo(gx, 0);
      ctx.lineTo(gx, h);
      ctx.stroke();
    }
    for (let gy = gridStep; gy < h; gy += gridStep) {
      ctx.beginPath();
      ctx.moveTo(0, gy);
      ctx.lineTo(w, gy);
      ctx.stroke();
    }

    // --- 外圈双环 ---
    ctx.strokeStyle = 'rgba(74, 144, 226, 0.55)';
    ctx.beginPath();
    ctx.arc(cx, cy, r, 0, Math.PI * 2);
    ctx.stroke();
    ctx.strokeStyle = 'rgba(255, 255, 255, 0.10)';
    ctx.beginPath();
    ctx.arc(cx, cy, r - 22, 0, Math.PI * 2);
    ctx.stroke();

    // --- 内圈虚线装饰环（机械感） ---
    ctx.setLineDash([3, 5]);
    ctx.strokeStyle = 'rgba(74, 144, 226, 0.18)';
    ctx.beginPath();
    ctx.arc(cx, cy, r - 58, 0, Math.PI * 2);
    ctx.stroke();
    ctx.beginPath();
    ctx.arc(cx, cy, r - 84, 0, Math.PI * 2);
    ctx.stroke();
    ctx.setLineDash([]);

    // --- 60 个分钟刻度（每 5 格加长加亮） ---
    for (let i = 0; i < 60; i++) {
      const rad = i * Math.PI / 30 - Math.PI / 2;
      const isMajor = i % 5 === 0;
      const rOuter = r - 6;
      const rInner = isMajor ? r - 16 : r - 11;
      ctx.strokeStyle = isMajor ? 'rgba(255, 255, 255, 0.75)' : 'rgba(160, 160, 160, 0.4)';
      ctx.lineWidth = isMajor ? 1.6 : 1;
      ctx.beginPath();
      ctx.moveTo(cx + rOuter * Math.cos(rad), cy + rOuter * Math.sin(rad));
      ctx.lineTo(cx + rInner * Math.cos(rad), cy + rInner * Math.sin(rad));
      ctx.stroke();
    }

    // --- 数字刻度 60（顶部）、05、10 ... 55 ---
    ctx.textAlign = 'center';
    ctx.textBaseline = 'middle';
    ctx.font = 'bold 12px sans-serif';
    const rNum = r - 30;
    for (let k = 0; k < 12; k++) {
      const num = k * 5;
      const labelStr = num === 0 ? '60' : this.pad2(num);
      const rad = k * Math.PI / 6 - Math.PI / 2;
      ctx.fillStyle = k === 0 ? THEME_COLOR : 'rgba(160, 160, 160, 0.9)';
      ctx.fillText(labelStr, cx + rNum * Math.cos(rad), cy + rNum * Math.sin(rad));
    }

    // --- 应用/功能文字环（12 个，均匀分布在相邻整点刻度之间，即偏移 15°） ---
    // 命中点击的项以主题色高亮（selectedAppIndex）
    ctx.font = '9px sans-serif';
    const rLabel = r - 20;
    for (let k = 0; k < 12; k++) {
      // k=0 位于 12 点与 1 点之间，顺时针一圈分布
      const rad = (15 + k * 30) * Math.PI / 180 - Math.PI / 2;
      ctx.fillStyle = k === this.selectedAppIndex ? THEME_COLOR : 'rgba(160, 160, 160, 0.85)';
      ctx.fillText(FACE_APPS[k].name, cx + rLabel * Math.cos(rad), cy + rLabel * Math.sin(rad));
    }
  }

  // ===================== 5. 半圆仪表绘制（心率区左右仪表） =====================
  private drawGauge(ctx: CanvasRenderingContext2D, progress: number): void {
    const w = ctx.width;
    const h = ctx.height;
    const cx = w / 2;
    const cy = h - 2;
    const r = w / 2 - 3;
    ctx.clearRect(0, 0, w, h);
    ctx.lineWidth = 3;
    // 灰色底轨半圆
    ctx.strokeStyle = 'rgba(255, 255, 255, 0.15)';
    ctx.beginPath();
    ctx.arc(cx, cy, r, Math.PI, Math.PI * 2);
    ctx.stroke();
    // 主题色进度弧
    ctx.strokeStyle = THEME_COLOR;
    ctx.lineCap = 'round';
    ctx.beginPath();
    ctx.arc(cx, cy, r, Math.PI, Math.PI + Math.PI * progress);
    ctx.stroke();
  }

  // ===================== 5. ECG 心电图波形绘制 =====================
  private drawEcg(): void {
    const ctx = this.ecgContext;
    const w = ctx.width;
    const h = ctx.height;
    const mid = h / 2;
    ctx.clearRect(0, 0, w, h);
    // 一个心跳周期的相对波形（负值向上）：平坦 -> 小波 -> 尖峰 -> 回落 -> 平坦
    const beat: number[] = [0, 0, -1.5, 1.5, -8, 5, 0.5, 0, 0, 0, 0];
    const stepX = 12;
    ctx.strokeStyle = HEART_COLOR;
    ctx.lineWidth = 1.4;
    ctx.shadowColor = HEART_COLOR;
    ctx.shadowBlur = 5;
    ctx.beginPath();
    ctx.moveTo(0, mid);
    const total = Math.ceil(w / stepX);
    for (let i = 1; i <= total; i++) {
      ctx.lineTo(i * stepX, mid + beat[i % beat.length]);
    }
    ctx.stroke();
    ctx.shadowBlur = 0;
  }

  // ===================== 1. 外部表圈层（最底层，承载应用环点击） =====================
  @Builder
  bezelLayer() {
    Canvas(this.bezelContext)
      .width('100%')
      .height('100%')
      .onReady(() => {
        this.drawBezel();
      })
      .onClick((event: ClickEvent) => {
        this.onFaceClick(event.x, event.y);
      })
      .zIndex(1)
  }

  // ===================== 2. 顶部区域层 =====================
  @Builder
  topAreaLayer() {
    // --- 左上角：电量图标 + 电量百分比 "25%" ---
    Row({ space: 3 }) {
      // 自绘电池图标（外框 + 25% 电量填充 + 正极凸点）
      Stack() {
        Rect({ width: 15, height: 8 })
          .fill(Color.Transparent)
          .stroke(TEXT_COLOR_SUB)
          .strokeWidth(1)
          .radius(2)
        Row() {
          Rect({ width: 3, height: 4 })
            .fill(THEME_COLOR)
        }
        .width(15)
        .height(8)
        .justifyContent(FlexAlign.Start)
        .alignItems(VerticalAlign.Center)
        .padding({ left: 1.5 })
      }
      .width(15)
      .height(8)
      Rect({ width: 2, height: 4 })
        .fill(TEXT_COLOR_SUB)
        .radius(1)
      Text('25%')
        .fontSize(10)
        .fontColor(TEXT_COLOR_MAIN)
    }
    .alignItems(VerticalAlign.Center)
    .position({ x: '13%', y: '12%' })
    .zIndex(2)

    // --- 正上方：星期文本 "星期二" ---
    Text(this.weekdayText)
      .fontSize(11)
      .fontColor(TEXT_COLOR_SUB)
      .position({ x: '50%', y: '12%' })
      .translate({ x: '-50%' })
      .zIndex(2)

    // --- 右上角：邮件图标 + 日期文本 "12-01" ---
    Row({ space: 3 }) {
      Text('✉')
        .fontSize(10)
        .fontColor(THEME_COLOR)
      Text(this.dateText)
        .fontSize(10)
        .fontColor(TEXT_COLOR_MAIN)
    }
    .alignItems(VerticalAlign.Center)
    .position({ x: '79%', y: '12%' })
    .translate({ x: '-50%' })
    .zIndex(2)

    // --- 正中央大字体：时间 "20:28"（加粗 + 主题色发光阴影） ---
    Text(this.timeText)
      .fontSize(46)
      .fontWeight(FontWeight.Bold)
      .fontColor(TEXT_COLOR_MAIN)
      .letterSpacing(2)
      .textShadow({ radius: 25, color: THEME_COLOR, offsetX: 0, offsetY: 0 })
      .position({ x: '50%', y: '18.5%' })
      .translate({ x: '-50%' })
      .zIndex(2)
  }

  // ===================== 3. 中部左侧区域：天气圆盘 =====================
  @Builder
  weatherLayer() {
    Stack() {
      // 圆形仪表盘背景（主题色半透明）
      Circle({ width: '100%', height: '100%' })
        .fill(PANEL_BG)
        .stroke(PANEL_BORDER)
        .strokeWidth(1)
      // 圆盘内容：月亮图标 / 温度大字 / 天气描述 / 最高最低温 / 空气质量
      Column({ space: 3 }) {
        Text('🌙')
          .fontSize(15)
        Text('17℃')
          .fontSize(22)
          .fontColor(TEXT_COLOR_MAIN)
          .fontWeight(FontWeight.Bold)
        Text('晴天晚')
          .fontSize(10)
          .fontColor(TEXT_COLOR_SUB)
        Text('14 - 23')
          .fontSize(11)
          .fontColor(THEME_COLOR)
          .fontWeight(FontWeight.Medium)
        Text('空气 优')
          .fontSize(8)
          .fontColor(TEXT_COLOR_SUB)
      }
      .alignItems(HorizontalAlign.Center)
    }
    .width('33%')
    .height('33%')
    .position({ x: '10.5%', y: '30%' })
    .zIndex(3)
  }

  // ===================== 3. 中部右侧区域：运动/健康圆盘 =====================
  @Builder
  healthLayer() {
    Stack() {
      // 圆形仪表盘背景（主题色半透明）
      Circle({ width: '100%', height: '100%' })
        .fill(PANEL_BG)
        .stroke(PANEL_BORDER)
        .strokeWidth(1)
      // 圆盘内容：活动图标 / 距离 "5.89km" / 时长 "7h46m"
      Column({ space: 4 }) {
        Text('🏃')
          .fontSize(15)
        Text('5.89km')
          .fontSize(17)
          .fontColor(TEXT_COLOR_MAIN)
          .fontWeight(FontWeight.Bold)
        Text('7h46m')
          .fontSize(13)
          .fontColor(TEXT_COLOR_SUB)
      }
      .alignItems(HorizontalAlign.Center)
    }
    .width('33%')
    .height('33%')
    .position({ x: '56.5%', y: '30%' })
    .zIndex(3)
  }

  // ===================== 4. 底部数据区：步数（左下角） =====================
  @Builder
  stepsBlock() {
    Column({ space: 2 }) {
      Text('👟')
        .fontSize(14)
      Text('8247')
        .fontSize(17)
        .fontColor(TEXT_COLOR_MAIN)
        .fontWeight(FontWeight.Bold)
      Text('步数')
        .fontSize(9)
        .fontColor(TEXT_COLOR_SUB)
    }
    .alignItems(HorizontalAlign.Center)
    .position({ x: '22%', y: '72%' })
    .translate({ x: '-50%' })
    .zIndex(4)
  }

  // ===================== 4. 底部数据区：热量（右下角） =====================
  @Builder
  caloriesBlock() {
    Column({ space: 2 }) {
      Text('🔥')
        .fontSize(14)
      Text('309')
        .fontSize(17)
        .fontColor(TEXT_COLOR_MAIN)
        .fontWeight(FontWeight.Bold)
      Text('热量')
        .fontSize(9)
        .fontColor(TEXT_COLOR_SUB)
    }
    .alignItems(HorizontalAlign.Center)
    .position({ x: '78%', y: '72%' })
    .translate({ x: '-50%' })
    .zIndex(4)
  }

  // ===================== 4. 底部中央：心率区（双半圆仪表 + BPM + ECG） =====================
  @Builder
  heartLayer() {
    Column({ space: 4 }) {
      Row({ space: 8 }) {
        // 左半圆仪表：显示 "64"
        Stack() {
          Canvas(this.gaugeLeftContext)
            .width(44)
            .height(26)
            .onReady(() => {
              this.drawGauge(this.gaugeLeftContext, 0.64);
            })
          Text('64')
            .fontSize(12)
            .fontColor(TEXT_COLOR_MAIN)
            .fontWeight(FontWeight.Bold)
            .offset({ y: 5 })
        }
        .width(44)
        .height(26)
        // 中间：红色爱心图标 + "BPM" 文本
        Column({ space: 1 }) {
          Path({ width: 20, height: 18, commands: HEART_PATH_CMDS })
            .fill(HEART_COLOR)
          Text('BPM')
            .fontSize(8)
            .fontColor(TEXT_COLOR_SUB)
        }
        .alignItems(HorizontalAlign.Center)
        // 右半圆仪表：显示 "90"
        Stack() {
          Canvas(this.gaugeRightContext)
            .width(44)
            .height(26)
            .onReady(() => {
              this.drawGauge(this.gaugeRightContext, 0.90);
            })
          Text('90')
            .fontSize(12)
            .fontColor(TEXT_COLOR_MAIN)
            .fontWeight(FontWeight.Bold)
            .offset({ y: 5 })
        }
        .width(44)
        .height(26)
      }
      .alignItems(VerticalAlign.Center)
      // ECG 心电图波浪线
      Canvas(this.ecgContext)
        .width(120)
        .height(20)
        .onReady(() => {
          this.drawEcg();
        })
    }
    .alignItems(HorizontalAlign.Center)
    .position({ x: '50%', y: '66%' })
    .translate({ x: '-50%' })
    .zIndex(4)
  }

  // ===================== 6. 指针层（叠加在最上层，zIndex 20+） =====================
  // 实现方式：Rect 配合 .rotate({ angle })，整层旋转容器绕表盘中心公转
  @Builder
  handsLayer() {
    // --- 时针（较短粗，白色，带投影） ---
    Stack() {
      Rect({ width: 7, height: HOUR_HAND_LEN })
        .fill(TEXT_COLOR_MAIN)
        .radius(3.5)
        .translate({ y: -HOUR_HAND_LEN / 2 })
        .shadow({ radius: 6, color: '#66000000', offsetX: 2, offsetY: 3 })
    }
    .width('100%')
    .height('100%')
    .rotate({ angle: this.hourAngle })
    .hitTestBehavior(HitTestMode.Transparent)
    .zIndex(20)

    // --- 分针（较长，白色，带投影） ---
    Stack() {
      Rect({ width: 5, height: MINUTE_HAND_LEN })
        .fill(TEXT_COLOR_MAIN)
        .radius(2.5)
        .translate({ y: -MINUTE_HAND_LEN / 2 })
        .shadow({ radius: 6, color: '#66000000', offsetX: 2, offsetY: 3 })
    }
    .width('100%')
    .height('100%')
    .rotate({ angle: this.minuteAngle })
    .hitTestBehavior(HitTestMode.Transparent)
    .zIndex(21)

    // --- 秒针（极细，亮蓝色，带反向小尾） ---
    Stack() {
      Rect({ width: 2, height: SECOND_HAND_LEN + SECOND_HAND_TAIL })
        .fill(THEME_COLOR)
        .translate({ y: -(SECOND_HAND_LEN - SECOND_HAND_TAIL) / 2 })
    }
    .width('100%')
    .height('100%')
    .rotate({ angle: this.secondAngle })
    .hitTestBehavior(HitTestMode.Transparent)
    .zIndex(22)

    // --- 中心轴帽（主题色圆点 + 白色内点） ---
    Stack() {
      Circle({ width: 13, height: 13 })
        .fill(THEME_COLOR)
      Circle({ width: 5, height: 5 })
        .fill(TEXT_COLOR_MAIN)
    }
    .hitTestBehavior(HitTestMode.Transparent)
    .zIndex(23)
  }

  // ===================== 页面入口 =====================
  build() {
    Stack() {
      this.bezelLayer()      // 1. 外部表圈（最底层）
      this.topAreaLayer()    // 2. 顶部区域
      this.weatherLayer()    // 3. 中部左侧：天气圆盘
      this.healthLayer()     // 3. 中部右侧：运动圆盘
      this.stepsBlock()      // 4. 左下角：步数
      this.caloriesBlock()   // 4. 右下角：热量
      this.heartLayer()      // 4. 底部中央：心率区 + ECG
      this.handsLayer()      // 5. 指针层（最上层）
    }
    .width('100%')
    .height('100%')
    .backgroundColor(BACKGROUND_COLOR)
    // 中心微亮的径向渐变，增强深色科技氛围
    .radialGradient({
      center: ['50%', '42%'],
      radius: '60%',
      colors: [['#1A2946', 0.0], [BACKGROUND_COLOR, 0.85]]
    })
  }
}
