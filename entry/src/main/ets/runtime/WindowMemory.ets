/**
 * 窗口尺寸记忆 + 冷启动居中（HarmonyOS 移植）
 *
 * 【r65 行为变更（主人明确要求）】
 *   · **位置**：每次冷启动都放到屏幕**正中**，不再沿用上次的位置；
 *   · **避让底部任务栏**：垂直居中是在"去掉任务栏高度后的可用区"里居中，
 *     保证窗口底边永远停在任务栏上方，不会被任务栏压住；
 *   · **尺寸**：仍然沿用上次的宽高（有上限约束，避免换小屏后撑爆）。
 *
 * 为什么位置不再记忆：r64 的实现注释说"把保存值夹到可见范围内"，但实际拿的是
 * `getWindowProperties().windowRect`（**当前窗口**矩形）当屏幕边界，且 x/y 只做了
 * `Math.max(0, ...)` 下界 —— 换显示器/改分辨率后旧坐标完全可能落在屏幕外，
 * 窗口直接"消失"。既然修复需要屏幕边界 + 任务栏避让，不如按主人要求直接居中。
 *
 * 实现要点（都是踩过的坑）：
 *   · 窗口**创建后**才能 resize/move，且必须 `loadContent` 之后（同 setColorMode）；
 *   · `resize` / `moveWindowTo` / `display.width|height` 的单位**都是 px**（已核对 SDK）；
 *   · 退出保存要防抖 —— onWindowStageDestroy 期间窗口可能已经不可查询，
 *     所以平时窗口尺寸变化时就顺手存，退出时再存一次兜底。
 */

import { window } from '@kit.ArkUI';
import { display } from '@kit.ArkUI';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN = 0x0000;
const TAG = 'MOTRIX-WINDOW';
const GEOMETRY_FILE = 'window-geometry.json';

/** 冷启动默认尺寸（px）。取一个在 2in1 上比较舒服的大小。 */
const DEFAULT_WIDTH = 1280;
const DEFAULT_HEIGHT = 820;
/** 最小尺寸（与 EntryAbility.setWindowLimits 的 vp 限制保持一致的量级） */
const MIN_WIDTH = 900;
const MIN_HEIGHT = 600;
/** 相对屏幕/可用区的最大占比，避免窗口比屏幕还大 */
const MAX_SCREEN_RATIO = 0.9;

interface WindowGeometry {
  width: number;
  height: number;
  x: number;
  y: number;
}

export class WindowMemory {
  private readonly storageDir: string;
  private last: WindowGeometry | null = null;
  private saveTimer: number = -1;
  /** 保存事件回调引用，页面/窗口销毁时可以精确 off 掉（r65） */
  private sizeCb: ((size: window.Size) => void) | null = null;
  private rectCb: (() => void) | null = null;

  constructor(filesDir: string) {
    this.storageDir = filesDir;
  }

  private get path(): string {
    return `${this.storageDir}/${GEOMETRY_FILE}`;
  }

  /** 读取上次保存的尺寸；没有/损坏都返回 null（位置字段已不再使用） */
  load(): WindowGeometry | null {
    try {
      if (!fs.accessSync(this.path)) {
        return null;
      }
      const parsed = JSON.parse(fs.readTextSync(this.path)) as WindowGeometry;
      if (typeof parsed.width !== 'number' || typeof parsed.height !== 'number') {
        return null;
      }
      if (parsed.width < 400 || parsed.height < 300) {
        return null;
      }
      // 不校验 x/y：r65 起位置一律重新计算，旧文件里的坐标直接忽略。
      return {
        width: parsed.width,
        height: parsed.height,
        x: typeof parsed.x === 'number' ? parsed.x : 0,
        y: typeof parsed.y === 'number' ? parsed.y : 0,
      };
    } catch (error) {
      return null;
    }
  }

  /**
   * 取底部系统避让区高度（px），用于把窗口底边挡在任务栏上方。
   *
   * 说明：PC 上任务栏属于系统避让区（TYPE_SYSTEM）的 bottomRect。
   * 拿不到就返回 0 —— 宁可窗口贴到底，也不要因为异常算错位置。
   */
  private avoidBottomPx(mainWindow: window.Window): number {
    try {
      const area = mainWindow.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
      const bottom = area !== undefined && area !== null ? area.bottomRect : undefined;
      if (bottom !== undefined && bottom !== null && bottom.height > 0) {
        return bottom.height;
      }
    } catch (error) {
      const err = error as BusinessError;
      hilog.debug(DOMAIN, TAG, 'getWindowAvoidArea failed: %{public}s', err.message);
    }
    return 0;
  }

  /**
   * 冷启动：把窗口放到屏幕正中（垂直方向在"去掉任务栏的可用区"里居中）。
   *
   * @param mainWindow 主窗口（必须已 loadContent）
   */
  async centerOnScreen(mainWindow: window.Window): Promise<void> {
    const saved = this.load();
    try {
      const scr = display.getDefaultDisplaySync();
      const screenW = scr.width;
      const screenH = scr.height;
      if (!(screenW > 0) || !(screenH > 0)) {
        hilog.warn(DOMAIN, TAG, 'centerOnScreen: 读不到屏幕尺寸，跳过');
        return;
      }
      const bottomAvoid = this.avoidBottomPx(mainWindow);
      // 可用高度 = 屏幕高 - 底部任务栏；极端情况下（避让区异常）至少留一半屏幕
      const usableH = Math.max(screenH - bottomAvoid, Math.floor(screenH * 0.5));

      const width = Math.round(Math.min(
        Math.max(saved !== null ? saved.width : DEFAULT_WIDTH, MIN_WIDTH),
        Math.floor(screenW * MAX_SCREEN_RATIO)
      ));
      const height = Math.round(Math.min(
        Math.max(saved !== null ? saved.height : DEFAULT_HEIGHT, MIN_HEIGHT),
        Math.floor(usableH * MAX_SCREEN_RATIO)
      ));

      // 水平：整屏居中；垂直：可用区（任务栏上方）居中
      const x = Math.max(0, Math.round((screenW - width) / 2));
      const y = Math.max(0, Math.round((usableH - height) / 2));

      await mainWindow.resize(width, height);
      // moveWindowTo 用屏幕绝对坐标（px）；部分窗口模式不允许移动，失败不致命
      await mainWindow.moveWindowTo(x, y).catch((error: BusinessError) => {
        hilog.debug(DOMAIN, TAG, 'moveWindowTo ignored: %{public}s', error.message);
      });
      this.last = { width, height, x, y };
      hilog.info(DOMAIN, TAG,
        'centered %{public}s (screen=%{public}dx%{public}d avoidBottom=%{public}d)',
        JSON.stringify(this.last), screenW, screenH, bottomAvoid);
    } catch (error) {
      const err = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'centerOnScreen failed: %{public}s', err.message);
    }
  }

  /** 订阅窗口**尺寸**变化：变化后防抖保存（位置变化不再关心） */
  watch(mainWindow: window.Window): void {
    try {
      this.sizeCb = (size: window.Size) => {
        void this.capture(mainWindow, size);
      };
      mainWindow.on('windowSizeChange', this.sizeCb);
      // 部分版本只有窗口矩形变化事件：尺寸也可能从那里变，兜一层
      try {
        this.rectCb = () => {
          void this.capture(mainWindow, undefined);
        };
        mainWindow.on('windowRectChange', this.rectCb);
      } catch {
        // 老版本没有该事件，忽略
      }
    } catch (error) {
      const err = error as BusinessError;
      hilog.warn(DOMAIN, TAG, 'watch failed: %{public}s', err.message);
    }
  }

  /** 取消订阅（r65：原来注册后从不 off，窗口对象生命周期内一直持有闭包） */
  unwatch(mainWindow: window.Window): void {
    try {
      if (this.sizeCb !== null) {
        mainWindow.off('windowSizeChange', this.sizeCb);
        this.sizeCb = null;
      }
      if (this.rectCb !== null) {
        mainWindow.off('windowRectChange', this.rectCb);
        this.rectCb = null;
      }
    } catch (error) {
      const err = error as BusinessError;
      hilog.debug(DOMAIN, TAG, 'unwatch ignored: %{public}s', err.message);
    }
  }

  private async capture(mainWindow: window.Window, size: window.Size | undefined): Promise<void> {
    try {
      const rect = mainWindow.getWindowProperties().windowRect;
      const next: WindowGeometry = {
        width: size !== undefined ? size.width : rect.width,
        height: size !== undefined ? size.height : rect.height,
        x: rect.left,
        y: rect.top,
      };
      if (this.last !== null
        && this.last.width === next.width
        && this.last.height === next.height) {
        return;
      }
      this.last = next;
      this.scheduleSave();
    } catch (error) {
      // 忽略：窗口可能正在销毁
    }
  }

  /** 防抖保存（300ms），避免拖动时频繁写盘 */
  private scheduleSave(): void {
    if (this.saveTimer >= 0) {
      clearTimeout(this.saveTimer);
    }
    this.saveTimer = setTimeout(() => {
      this.saveTimer = -1;
      this.flush();
    }, 300) as number;
  }

  /** 立即落盘（退出时兜底调用） */
  flush(): void {
    if (this.saveTimer >= 0) {
      clearTimeout(this.saveTimer);
      this.saveTimer = -1;
    }
    const geometry = this.last;
    if (geometry === null) {
      return;
    }
    try {
      const file = fs.openSync(
        this.path,
        fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC
      );
      fs.writeSync(file.fd, JSON.stringify(geometry));
      fs.closeSync(file);
    } catch (error) {
      hilog.debug(DOMAIN, TAG, 'flush failed');
    }
  }
}