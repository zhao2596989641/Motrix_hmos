/**
 * 系统托盘（HarmonyOS PC / 2in1）
 *
 * 能力来源：HMS `DeskTopExtensionKit` 的 `statusBarManager.addToStatusBar()`
 * （`@hms.pcService.statusBarManager.d.ts`，`@since 5.0.0(12)`）。普通三方应用可用、
 * 无需额外权限声明；仅中国大陆境内的 HarmonyOS PC 支持。
 *
 * 【鸿蒙托盘交互与 Windows 不同】（维护者 2026-11-25 明确，本机 Clash 鸿蒙版已验证）
 *   · **左键** → 系统弹出 `quickOperation.abilityName` 指定的 **StatusBarViewExtensionAbility**，
 *     面板里可以放完整 ArkUI 组件，做状态展示与就地控制（见 pages/TrayPanel.ets）；
 *   · **右键** → 系统展示菜单项；菜单项 action 只能"启动应用内的 UIAbility"，
 *     所以菜单负责"**打开应用并跳到对应页面**"。**必须至少有一项"打开 Motrix"**。
 *
 * 【为什么还要 hold 一个后台 Ability】主窗口"点关闭 → 收进托盘"用 hideAbility()，
 * 它的 SDK 前置是本应用已贴在状态栏图标上；`BackGroundAbility` 就是这层挂靠。
 *
 * 【失败处理】设备不支持（抛 801 / 模块不存在）时整块功能静默跳过，只留诊断日志，
 * 不影响应用启动与下载；此时主窗口关闭仍走系统默认（退出）。
 */

import { common, contextConstant, StartOptions, Want } from '@kit.AbilityKit';
import { BusinessError, emitter } from '@kit.BasicServicesKit';
import { statusBarManager } from '@kit.DeskTopExtensionKit';
import { image } from '@kit.ImageKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { readTraySnapshot } from './TrayBridge';

const DOMAIN = 0x0000;
const TAG = 'MOTRIX-TRAY';

/** 菜单码前缀：页面项 = tray:page:<hash 路由> */
const MENU_PAGE_PREFIX = 'tray:page:';
/** 打开主界面（不切页） */
export const TRAY_MENU_SHOW = 'tray:show';
/**
 * 左键面板高度（vp）。
 *
 * 面板内容：传输卡（折线图 + 四项指标）+ 任务概览卡 + 下载任务卡（内部滚动）+ 底部"打开 Motrix"。
 * r56：880 → 740。维护者反馈"没有任务时下载任务卡还是一整块、显得空"，
 * 按列表高度的 2/3 缩减面板整体高度（卡片按 layoutWeight 等比压缩，列表仍可内部滚动）。
 */
const PANEL_HEIGHT = 740;

/**
 * 托盘图标颜色（r74，对应上游设置 app.trayIconColor）。
 *
 * 鸿蒙的 StatusBarIcon 只有 white（深色背景用）/ black（浅色背景用）两个槽位，
 * 由系统按壁纸/面板明暗自动挑；没有"直接设颜色"的接口，但传进槽位的**可以是彩色图**
 * （系统不会强制反色）：上游 Windows 托盘就是彩色图标，Clash 鸿蒙版开 TUN 也是把
 * 渐变彩色 PNG 同时填进两个槽位直接显示彩色。
 *   · auto    : 两张图各给对应颜色，交给系统自动挑（= 跟随系统面板）
 *   · light   : 两张字段都填白色图 ⇒ 不管背景如何都显示浅色图标（深色面板）
 *   · dark    : 两张字段都填黑色图 ⇒ 永远显示深色图标（浅色面板）
 *   · colorful: 两张字段都填同一张彩色图（tray_colorful.png，上游彩色托盘图）⇒ 显示彩色
 */
const ICON_COLOR_AUTO = 'auto';
const ICON_COLOR_LIGHT = 'light';
const ICON_COLOR_DARK = 'dark';
const ICON_COLOR_COLORFUL = 'colorful';
/** 与宿主 tray-state.json 的刷新节奏一致（1s）；只有值变了才真去更新系统图标 */
const ICON_COLOR_POLL_MS = 1000;

export class SystemTray {
  private readonly context: common.UIAbilityContext;
  private added: boolean = false;
  private bgHeld: boolean = false;
  private iconClickHandler: ((data: emitter.EventData) => void) | null = null;
  private menuClickHandler: ((data: emitter.EventData) => void) | null = null;
  /** r74：托盘图标颜色轮询（宿主写 tray-state.json → 这里每秒看一次） */
  private iconColorTimer: number = -1;
  private appliedIconColor: string = ICON_COLOR_AUTO;
  private iconColorUpdating: boolean = false;

  constructor(context: common.UIAbilityContext) {
    this.context = context;
  }

  isInstalled(): boolean {
    return this.added;
  }

  /**
   * 把图标加到系统状态栏。
   *
   * @returns 是否成功（不支持时返回 false，调用方无需处理）
   */
  async add(): Promise<boolean> {
    if (this.added) {
      return true;
    }
    try {
      // 冷启动用快照里上次保存的颜色直接建图标，避免"先 auto 再变"的闪烁
      const initialColor = this.readIconColor();
      const icons = await this.loadIcons(initialColor);
      if (icons === null) {
        hilog.warn(DOMAIN, TAG, 'tray icons unavailable, skip');
        return false;
      }
      const item: statusBarManager.StatusBarItem = {
        icons: icons,
        quickOperation: {
          title: 'Motrix',
          height: PANEL_HEIGHT,
          abilityName: 'TrayStatusBarAbility',
          moduleName: 'entry',
        },
        hoverTips: 'Motrix',
        statusBarGroupMenu: this.buildMenus(),
      };
      statusBarManager.addToStatusBar(this.context, item);
      this.added = true;
      this.appliedIconColor = initialColor;
      this.startIconColorWatch();
      hilog.info(DOMAIN, TAG, 'tray icon added color=%{public}s', initialColor);
      // 挂靠后台 Ability（见文件头注释），必须在图标加成功之后
      setTimeout(() => {
        this.holdBackgroundAbility();
      }, 300);
      return true;
    } catch (error) {
      const err = error as BusinessError;
      // 801 = 能力不支持（非 PC / 非中国大陆版本）
      hilog.warn(DOMAIN, TAG, 'addToStatusBar failed: %{public}d %{public}s',
        err.code, err.message);
      return false;
    }
  }

  /**
   * 订阅托盘交互事件。
   *
   * 官方机制（`@hms.pcService.statusBarManager.d.ts`）：
   *   · `on('statusBarIconClick')` —— 左键点击图标；
   *     我们有 quickOperation 面板时，系统会先弹面板，这个回调可能不触发（不用它）；
   *   · `on('rightMenuClick')` —— 带 `menuCode` 且 `notifyOnly:true` 的菜单项被点击，
   *     `emitter.EventData.data` 里承载菜单码（不同版本形态不一：字符串 JSON 或对象）。
   */
  registerListeners(handleMenuCode: (menuCode: string) => void): void {
    this.unregisterListeners();
    const onIcon = (data: emitter.EventData): void => {
      // 面板已在左键弹出；这里只留痕，不再额外拉窗口（否则点了图标会同时弹面板+跳主窗）
      hilog.info(DOMAIN, TAG, 'tray icon clicked (panel handled by system)');
    };
    const onMenuEvent = (data: emitter.EventData): void => {
      const code = SystemTray.extractMenuCode(data);
      hilog.info(DOMAIN, TAG, 'tray menu clicked: %{public}s', code);
      if (code.length > 0) {
        handleMenuCode(code);
      }
    };
    this.iconClickHandler = onIcon;
    this.menuClickHandler = onMenuEvent;
    try {
      statusBarManager.on('statusBarIconClick', onIcon);
    } catch (error) {
      const err = error as BusinessError;
      hilog.debug(DOMAIN, TAG, 'statusBarIconClick not supported: %{public}s', err.message);
    }
    try {
      statusBarManager.on('rightMenuClick', onMenuEvent);
    } catch (error) {
      const err = error as BusinessError;
      hilog.debug(DOMAIN, TAG, 'rightMenuClick not supported: %{public}s', err.message);
    }
  }

  private unregisterListeners(): void {
    try {
      if (this.iconClickHandler !== null) {
        statusBarManager.off('statusBarIconClick', this.iconClickHandler);
        this.iconClickHandler = null;
      }
    } catch (error) {
      // 忽略
    }
    try {
      if (this.menuClickHandler !== null) {
        statusBarManager.off('rightMenuClick', this.menuClickHandler);
        this.menuClickHandler = null;
      }
    } catch (error) {
      // 忽略
    }
  }

  /** 移除状态栏图标（退出时调用，避免残留"幽灵图标"） */
  remove(): void {
    this.unregisterListeners();
    this.stopIconColorWatch();
    if (!this.added) {
      return;
    }
    try {
      statusBarManager.removeFromStatusBar(this.context);
      this.added = false;
      hilog.info(DOMAIN, TAG, 'tray icon removed');
    } catch (error) {
      const err = error as BusinessError;
      hilog.debug(DOMAIN, TAG, 'removeFromStatusBar ignored: %{public}s', err.message);
    }
  }

  /**
   * 右键菜单。
   *
   * 顺序按"用户最常做"排：打开主界面 → 三个常用页面。
   * **不放"退出"**：系统右键菜单自带退出项（维护者 2026-11-26 明确要求去掉我们的，
   * 避免出现两个"退出"）；系统退出会走 onPrepareToTerminate/onDestroy 收尾。
   * 每项都设 `notifyOnly: true` + 唯一 menuCode，点击由 `rightMenuClick` 统一处理：
   *   · 页面项先唤回主窗口，再把 Web UI 的 hash 路由切过去（见 EntryAbility.navigateWeb）。
   */
  private buildMenus(): statusBarManager.StatusBarGroupMenu[] {
    const openGroup: statusBarManager.StatusBarMenuItem[] = [
      this.menuItem('打开 Motrix', TRAY_MENU_SHOW),
    ];
    const pageGroup: statusBarManager.StatusBarMenuItem[] = [
      this.pageItem('下载任务', '/downloads/all'),
      this.pageItem('通知', '/notifications'),
      this.pageItem('设置', '/settings'),
    ];
    return [openGroup, pageGroup];
  }

  private menuItem(title: string, code: string): statusBarManager.StatusBarMenuItem {
    const item: statusBarManager.StatusBarMenuItem = {
      title: title,
      menuCode: code,
      menuAction: {
        // notifyOnly 时 abilityName 仍必须是合法名字（空串会弹"未知打开方式"，Clash 实机踩过）
        abilityName: this.context.abilityInfo.name,
        moduleName: this.context.abilityInfo.moduleName,
        notifyOnly: true,
        // menuAction.menuCode 在 6.1.1(24) 起标 deprecated，但官方文档同时说明：
        // 若 item 级 menuCode 也存在则以它为准 —— 两个都写，兼容更老的系统版本，
        // 代价只是一条废弃字段（Clash 鸿蒙版就是这么干的）。
        menuCode: code,
      },
    };
    return item;
  }

  private pageItem(title: string, route: string): statusBarManager.StatusBarMenuItem {
    return this.menuItem(title, `${MENU_PAGE_PREFIX}${route}`);
  }

  /** 菜单码解析：兼容"字符串 JSON"与"对象 map"两种回调形态 */
  private static extractMenuCode(data: emitter.EventData): string {
    const payload = data.data;
    if (payload === undefined || payload === null) {
      return '';
    }
    if (typeof payload === 'string') {
      const text = payload as string;
      try {
        const parsed = JSON.parse(text) as Record<string, Object>;
        return SystemTray.pickCode(parsed);
      } catch (error) {
        return text;
      }
    }
    const map = payload as Record<string, Object>;
    return SystemTray.pickCode(map);
  }

  private static pickCode(map: Record<string, Object>): string {
    const raw = map['menuCode'] !== undefined ? map['menuCode'] : map['code'];
    if (raw === undefined || raw === null) {
      return '';
    }
    const text = String(raw);
    return text;
  }

  /**
   * 把本进程挂到状态栏图标上（官方 PC 托盘后台保活做法）。
   *
   * hideAbility() 的 SDK 前置就是"应用已挂到状态栏"；没有这步，
   * "关闭窗口收进托盘"会失败，只能退化成最小化。
   */
  private holdBackgroundAbility(): void {
    if (this.bgHeld) {
      return;
    }
    try {
      const bundleName = this.context.abilityInfo.bundleName;
      const want: Want = {
        bundleName: bundleName,
        moduleName: this.context.abilityInfo.moduleName,
        abilityName: 'BackGroundAbility',
      };
      const options: StartOptions = {
        processMode: contextConstant.ProcessMode.NEW_PROCESS_ATTACH_TO_STATUS_BAR_ITEM,
        startupVisibility: contextConstant.StartupVisibility.STARTUP_HIDE,
      };
      this.context.startAbility(want, options).then(() => {
        this.bgHeld = true;
        hilog.info(DOMAIN, TAG, 'background ability attached to status bar');
      }).catch((error: BusinessError) => {
        hilog.warn(DOMAIN, TAG, 'hold background ability failed: %{public}d %{public}s',
          error.code, error.message);
      });
    } catch (error) {
      const err = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'hold background ability threw: %{public}s', err.message);
    }
  }

  /** 从快照读当前图标颜色（宿主按 1s 写；旧快照/没有字段按 auto） */
  private readIconColor(): string {
    const snapshot = readTraySnapshot(this.context.filesDir);
    if (snapshot === null) {
      return ICON_COLOR_AUTO;
    }
    return SystemTray.normalizeIconColor(snapshot.trayIconColor);
  }

  private static normalizeIconColor(raw: string | undefined): string {
    if (raw === ICON_COLOR_LIGHT || raw === ICON_COLOR_DARK || raw === ICON_COLOR_COLORFUL) {
      return raw;
    }
    return ICON_COLOR_AUTO;
  }

  private startIconColorWatch(): void {
    this.stopIconColorWatch();
    this.iconColorTimer = setInterval(() => {
      this.refreshIconColor();
    }, ICON_COLOR_POLL_MS);
  }

  private stopIconColorWatch(): void {
    if (this.iconColorTimer !== -1) {
      clearInterval(this.iconColorTimer);
      this.iconColorTimer = -1;
    }
  }

  /**
   * 每秒看一次宿主快照里的 trayIconColor；只有变化并且图标仍挂着才更新。
   * 快照读不到（宿主还没起来/已退出）时保持现状，不要重置成 auto。
   */
  private refreshIconColor(): void {
    if (!this.added || this.iconColorUpdating) {
      return;
    }
    const snapshot = readTraySnapshot(this.context.filesDir);
    if (snapshot === null) {
      return;
    }
    const next = SystemTray.normalizeIconColor(snapshot.trayIconColor);
    if (next === this.appliedIconColor) {
      return;
    }
    this.iconColorUpdating = true;
    void this.updateIconColor(next).then((ok: boolean) => {
      if (ok) {
        this.appliedIconColor = next;
      }
      this.iconColorUpdating = false;
    });
  }

  /** 调系统接口换图标；失败不更新 appliedIconColor，下一 tick 还会重试 */
  private async updateIconColor(color: string): Promise<boolean> {
    try {
      const icons = await this.loadIcons(color);
      if (icons === null) {
        return false;
      }
      // 只传像素图（不重建菜单/面板），系统接口 from API 12；调用太频繁会报 1010710003，
      // 所以只在设置真的变了时调一次。
      statusBarManager.updateStatusBarIcon(this.context, icons);
      hilog.info(DOMAIN, TAG, 'tray icon color -> %{public}s', color);
      return true;
    } catch (error) {
      const err = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'updateStatusBarIcon failed: %{public}d %{public}s',
        err.code, err.message);
      return false;
    }
  }

  /**
   * 加载白/黑两套图标（r54：华为设计规范要求的**单色自适应**状态栏图标）。
   *
   * 官方口径（`statusBarManager.StatusBarIcon`）：
   *   · `white` —— 深色壁纸下展示，**建议纯白色**图标；
   *   · `black` —— 浅色壁纸下展示，**建议纯黑色**图标；
   *   · 建议尺寸 24vp × 24vp，支持 SVG/PNG 等。
   *
   * 以前这里白/黑都读 `app.media.startIcon`（彩色应用图标），在深色壁纸上
   * 边缘发灰、不像系统图标。现在改成 rawfile 里两张手写的单色 SVG
   * （`tray_white.svg` / `tray_black.svg`，形状取自上游 extra/tray/tray.svg）。
   * rawfile 读取失败时退回彩色 startIcon，保证图标至少能出来。
   *
   * r74：`color` 为 light / dark 时把同一张单色图填进 white/black 两个字段，
   * 强制系统始终显示该颜色的图标（详见文件顶部 ICON_COLOR_* 注释）。
   * r75：`color` 为 colorful 时两个字段都填彩色图（系统不会反色/强制单色）。
   */
  private async loadIcons(color: string = ICON_COLOR_AUTO): Promise<statusBarManager.StatusBarIcon | null> {
    if (color === ICON_COLOR_COLORFUL) {
      const colorful = await this.loadRawImage('tray_colorful.png');
      if (colorful !== null) {
        return { white: colorful, black: colorful };
      }
      hilog.warn(DOMAIN, TAG, 'colorful tray png unavailable, fallback to monochrome');
    }
    const white = await this.loadRawImage('tray_white.svg');
    const black = await this.loadRawImage('tray_black.svg');
    if (white !== null && black !== null) {
      if (color === ICON_COLOR_LIGHT) {
        return { white: white, black: white };
      }
      if (color === ICON_COLOR_DARK) {
        return { white: black, black: black };
      }
      return { white: white, black: black };
    }
    hilog.warn(DOMAIN, TAG, 'monochrome tray svg unavailable, fallback to startIcon');
    try {
      const fallback = await this.loadPixelMap($r('app.media.startIcon').id);
      if (fallback === null) {
        return null;
      }
      return { white: fallback, black: fallback };
    } catch (error) {
      const err = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'loadIcons fallback failed: %{public}s', err.message);
      return null;
    }
  }

  /** 从 rawfile 读图（单色 SVG 或彩色 PNG）并转 PixelMap（官方示例的做法） */
  private async loadRawImage(name: string): Promise<image.PixelMap | null> {
    try {
      const data = await this.context.resourceManager.getRawFileContent(name);
      const source = image.createImageSource(data.buffer as ArrayBuffer);
      if (source === undefined || source === null) {
        return null;
      }
      return await source.createPixelMap();
    } catch (error) {
      const err = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'loadRawImage(%{public}s) failed: %{public}s', name, err.message);
      return null;
    }
  }

  private async loadPixelMap(resourceId: number): Promise<image.PixelMap | null> {
    try {
      const data = await this.context.resourceManager.getMediaContent(resourceId);
      const source = image.createImageSource(data.buffer as ArrayBuffer);
      if (source === undefined || source === null) {
        return null;
      }
      return await source.createPixelMap();
    } catch (error) {
      const err = error as BusinessError;
      hilog.debug(DOMAIN, TAG, 'loadPixelMap failed: %{public}s', err.message);
      return null;
    }
  }
}