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
import { readTraySnapshot, TraySnapshot } from './TrayBridge';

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
 * 托盘图标颜色（r74；r75 加 colorful；r76 对齐上游语义）。
 *
 * 鸿蒙的 StatusBarIcon 只有 white（深色背景用）/ black（浅色背景用）两个槽位，
 * 但传进槽位的**可以是彩色图**（系统不会强制反色）：上游 Windows 托盘就是彩色图标，
 * Clash 鸿蒙版开 TUN 也是把渐变彩色 PNG 同时填进两个槽位直接显示彩色。
 * 与上游 tray-icon.ts 的 Linux provider 保持同一套语义：
 *   · auto    : 跟随**应用主题**（上游 nativeTheme.themeSource = app.theme）——
 *               appTheme=dark → 浅色（白）图标；appTheme=light → 深色（黑）图标；
 *               appTheme=system → 按系统深浅色（AppStorage 'motrix.systemColorMode'）
 *   · light   : 浅色图标（深色面板）→ 两张字段都填白色图
 *   · dark    : 深色图标（浅色面板）→ 两张字段都填黑色图
 *   · colorful: 两张字段都填同一张彩色图（tray_colorful.png，上游彩色托盘图）⇒ 显示彩色
 */
const ICON_COLOR_AUTO = 'auto';
const ICON_COLOR_LIGHT = 'light';
const ICON_COLOR_DARK = 'dark';
const ICON_COLOR_COLORFUL = 'colorful';
/** 与宿主 tray-state.json 的刷新节奏一致（1s）；只有值变了才真去更新系统图标 */
const ICON_COLOR_POLL_MS = 1000;

/**
 * 托盘左键单击行为（r76，鸿蒙专属设置 app.trayClickAction；上游没有这个设置，
 * 桌面端按平台固定：macOS 左键弹菜单、Windows/Linux 左键切换主窗口）。
 *   · panel : quickOperation.abilityName = 'TrayStatusBarAbility' ⇒ 系统弹出托盘面板（默认）
 *   · window: quickOperation.abilityName = '' ⇒ 不弹面板，点击交给 statusBarIconClick
 *             事件（官方文档：空串时由 statusBarIconClick 处理）⇒ 直接唤回主窗口
 */
const TRAY_CLICK_PANEL = 'panel';
const TRAY_CLICK_WINDOW = 'window';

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
  /**
   * r76：**当前已注册到系统**的左键单击行为（panel / window）；r77：它只表示
   * 系统里 quickOperation 的真实状态，设置里想要的值可能更早变化但还没能应用。
   */
  private clickAction: string = TRAY_CLICK_PANEL;
  /**
   * r77：应用是否有前台窗口。
   *
   * 系统 `removeFromStatusBar` 在没有前台窗口时会报 1010710004
   * （"The icon cannot be deleted when no window is in the foreground"），
   * 于是"删旧图标→按新 quickOperation 重挂"只在有前台窗口时才可能成功；
   * 主窗口收进托盘时改设置只能先记下，等回到前台再应用。
   */
  private appForeground: boolean = true;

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
      // 冷启动用快照里上次保存的设置在第一次挂图标时就生效，避免"先默认再变"的闪烁
      const snapshot = readTraySnapshot(this.context.filesDir);
      this.clickAction = SystemTray.normalizeClickAction(
        snapshot === null ? undefined : snapshot.trayClickAction
      );
      const initialColor = this.resolveIconColor(snapshot);
      const icons = await this.loadIcons(initialColor);
      if (icons === null) {
        hilog.warn(DOMAIN, TAG, 'tray icons unavailable, skip');
        return false;
      }
      const item: statusBarManager.StatusBarItem = {
        icons: icons,
        quickOperation: this.buildQuickOperation(),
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
   *     quickOperation.abilityName 非空时系统先弹面板，这个回调可能不触发；
   *     r76 起当 clickAction=window（abilityName 空串）时，这个回调就是"直接打开主窗口"的入口；
   *   · `on('rightMenuClick')` —— 带 `menuCode` 且 `notifyOnly:true` 的菜单项被点击，
   *     `emitter.EventData.data` 里承载菜单码（不同版本形态不一：字符串 JSON 或对象）。
   */
  registerListeners(
    handleMenuCode: (menuCode: string) => void,
    handleIconClick: (() => void) | null = null
  ): void {
    this.unregisterListeners();
    const onIcon = (data: emitter.EventData): void => {
      if (this.clickAction === TRAY_CLICK_WINDOW) {
        // r76：左键设为「直接打开软件」时，系统不弹面板，点击事件在这里处理
        hilog.info(DOMAIN, TAG, 'tray icon clicked -> open main window');
        if (handleIconClick !== null) {
          handleIconClick();
        } else {
          handleMenuCode(TRAY_MENU_SHOW);
        }
        return;
      }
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
        // 16000068 = ability already running（重挂图标后再挂靠会撞上，HarmonyOS 不允许重复 start）
        // 既然已在运行，挂靠关系仍在 ⇒ 当作已挂上，不再每轮刷 warn。
        if (error.code === 16000068) {
          this.bgHeld = true;
          hilog.info(DOMAIN, TAG, 'background ability already running; keep attachment');
          return;
        }
        hilog.warn(DOMAIN, TAG, 'hold background ability failed: %{public}d %{public}s',
          error.code, error.message);
      });
    } catch (error) {
      const err = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'hold background ability threw: %{public}s', err.message);
    }
  }

  /**
   * 把快照里的设置解析成真正要显示的图标颜色（r76 对齐上游）。
   *   · light / dark / colorful 直接使用；
   *   · auto 跟随应用主题：appTheme=dark→light（白图），appTheme=light→dark（黑图），
   *     appTheme=system → 按系统深浅色（AppStorage 'motrix.systemColorMode'）。
   *   · 快照缺失（宿主未就绪）时返回 auto（白/黑各一张交给系统）。
   */
  private resolveIconColor(snapshot: TraySnapshot | null): string {
    if (snapshot === null) {
      return ICON_COLOR_AUTO;
    }
    const raw = SystemTray.normalizeIconColor(snapshot.trayIconColor);
    if (raw !== ICON_COLOR_AUTO) {
      return raw;
    }
    const appTheme = snapshot.appTheme;
    if (appTheme === 'dark') {
      return ICON_COLOR_LIGHT;
    }
    if (appTheme === 'light') {
      return ICON_COLOR_DARK;
    }
    // 应用主题=system（或旧快照没有 appTheme）：按系统深浅色
    let systemMode = '';
    try {
      systemMode = AppStorage.get<string>('motrix.systemColorMode') ?? '';
    } catch (error) {
      systemMode = '';
    }
    return systemMode === 'dark' ? ICON_COLOR_LIGHT : ICON_COLOR_DARK;
  }

  private static normalizeIconColor(raw: string | undefined): string {
    if (raw === ICON_COLOR_LIGHT || raw === ICON_COLOR_DARK || raw === ICON_COLOR_COLORFUL) {
      return raw;
    }
    return ICON_COLOR_AUTO;
  }

  private static normalizeClickAction(raw: string | undefined): string {
    return raw === TRAY_CLICK_WINDOW ? TRAY_CLICK_WINDOW : TRAY_CLICK_PANEL;
  }

  /** 按当前 clickAction 构造 quickOperation（见文件顶部 TRAY_CLICK_* 注释） */
  private buildQuickOperation(): statusBarManager.QuickOperation {
    if (this.clickAction === TRAY_CLICK_WINDOW) {
      // abilityName 空串 ⇒ 不弹面板，点击交给 statusBarIconClick 事件（官方文档）
      return {
        title: 'Motrix',
        height: 1,
        abilityName: '',
        moduleName: 'entry',
      };
    }
    return {
      title: 'Motrix',
      height: PANEL_HEIGHT,
      abilityName: 'TrayStatusBarAbility',
      moduleName: 'entry',
    };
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
    if (this.iconColorUpdating) {
      return;
    }
    const snapshot = readTraySnapshot(this.context.filesDir);
    if (snapshot === null) {
      return;
    }
    if (!this.added) {
      // 重挂图标失败后（例如系统报 1010710003）下一 tick 再试一次
      this.iconColorUpdating = true;
      void this.add().then((ok: boolean) => {
        hilog.info(DOMAIN, TAG, 'tray re-add retry -> %{public}s', String(ok));
        this.iconColorUpdating = false;
      });
      return;
    }
    const nextAction = SystemTray.normalizeClickAction(snapshot.trayClickAction);
    if (nextAction !== this.clickAction) {
      // quickOperation 不能原地更新（Clash 鸿蒙版实机结论）⇒ 摘掉图标按新模式重挂。
      // r77：但 removeFromStatusBar 在"没有前台窗口"时会报 1010710004 ⇒ 隐藏到托盘期间
      // 只记下待应用；等回到前台（onForeground / restoreMainWindow / statusBarIconClick
      // 唤回窗口）再由 tryApplyPendingClickAction() 应用。图标颜色仍可继续刷新。
      if (this.appForeground) {
        this.reapplyForClickAction(nextAction);
        return;
      }
    }
    const next = this.resolveIconColor(snapshot);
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

  /**
   * 左键单击行为变了：摘掉状态栏图标 → 按新的 quickOperation 重新挂上。
   * 注意不调 remove()：那会 unregisterListeners（右键菜单/点击回调就没了）；
   * 也不 stopIconColorWatch（失败时下一 tick 还要靠它重试）。
   */
  private reapplyForClickAction(action: string): void {
    if (!this.added || this.iconColorUpdating) {
      return;
    }
    this.iconColorUpdating = true;
    hilog.info(DOMAIN, TAG, 'tray click action changed -> %{public}s; re-adding icon', action);
    try {
      statusBarManager.removeFromStatusBar(this.context);
    } catch (error) {
      // r77：1010710004 = 没有前台窗口时不允许删图标。此时图标还在（旧 quickOperation 有效），
      // 绝不能继续 add（重复 add 无效），也不能把 clickAction 改成新值——否则本地以为已经是
      // 新模式、系统还在旧模式，点击行为就彻底错位（r76 的 bug：panel 模式下点了没反应）。
      const err = error as BusinessError;
      this.iconColorUpdating = false;
      hilog.warn(DOMAIN, TAG,
        'removeFromStatusBar for click action failed: %{public}d %{public}s; keep old mode, retry when foreground',
        err.code, err.message);
      return;
    }
    // 只有 remove 成功后才认为系统里的 quickOperation 已换掉
    this.clickAction = action;
    this.added = false;
    // 重新 add 后要再挂一次后台 Ability（Clash 的 applyTrayEvent 重装后也是这样做的）：
    // 摘掉图标可能同时断开"贴托盘"的挂靠；reset bgHeld 让 add() 里的 holdBackgroundAbility 真正执行
    this.bgHeld = false;
    void this.add().then((ok: boolean) => {
      hilog.info(DOMAIN, TAG, 'tray re-added for click action %{public}s -> %{public}s',
        action, String(ok));
      this.iconColorUpdating = false;
    });
  }

  /**
   * r77：应用回到前台时补做"切换左键单击行为"。
   * EntryAbility 在 onForeground / restoreMainWindow 成功 / statusBarIconClick 唤回后调用。
   */
  setAppForeground(foreground: boolean): void {
    this.appForeground = foreground;
    if (foreground) {
      this.tryApplyPendingClickAction();
    }
  }

  /** 有待应用的左键单击行为且当前有前台窗口 → 立刻重挂图标 */
  private tryApplyPendingClickAction(): void {
    if (!this.added || this.iconColorUpdating) {
      return;
    }
    const snapshot = readTraySnapshot(this.context.filesDir);
    if (snapshot === null) {
      return;
    }
    const desired = SystemTray.normalizeClickAction(snapshot.trayClickAction);
    if (desired !== this.clickAction) {
      this.reapplyForClickAction(desired);
    }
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