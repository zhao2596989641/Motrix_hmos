/**
 * 端侧 Node 的**提前启动**入口（r48 冷启动）。
 *
 * 背景：Node 起来到 ready 大约 2.5s，而 ArkTS 这侧的窗口/页面/ArkWeb 初始化也要几百毫秒。
 * 原来是在 `Index.aboutToAppear`（页面创建后）才 `new MotrixHost().start()`，两段完全串行。
 * 现在改成：窗口一创建（`onWindowStageCreate`，loadContent 之前）就先发 start，页面这边
 * 只是 await 同一个 Promise —— Node 启动与 UI/ArkWeb 初始化并行。
 *
 * 幂等：`--jitless` 进程内 Node 只能起一次（原生层会拒绝第二次），所以这里也保证只 start 一次。
 */
import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { MotrixHost, StartOutcome } from './MotrixHost';

const DOMAIN = 0x0000;
const TAG = 'MOTRIX-BOOT';

let sharedHost: MotrixHost | null = null;
let startPromise: Promise<StartOutcome> | null = null;

/**
 * 尽早启动端侧 Node（幂等）。调用方可以立刻拿到 Promise，也可以之后再来 await。
 */
export function preStartHost(context: common.UIAbilityContext): Promise<StartOutcome> {
  if (sharedHost === null) {
    sharedHost = new MotrixHost(context);
  }
  if (startPromise === null) {
    hilog.info(DOMAIN, TAG, 'preStartHost: 提前启动端侧 Node（与 UI 初始化并行）');
    startPromise = sharedHost.start();
    // 只做“避免 unhandled rejection”的兜底；真正的失败由 Index.boot() await 后走错误页。
    startPromise.catch((error: Error) => {
      hilog.error(DOMAIN, TAG, 'preStartHost rejected: %{public}s', error.message);
    });
  }
  return startPromise;
}

/** 取共享的宿主实例 + 启动 Promise（Index 用它，避免重复 new MotrixHost）。 */
export function acquireHost(context: common.UIAbilityContext): HostBootHandle {
  const start = preStartHost(context);
  return { host: sharedHost as MotrixHost, start: start };
}

/**
 * r65：启动失败后复位启动闸门，让"重试"真的能重来一次。
 *
 * 背景：`startPromise` 一旦缓存就永不复位，而错误页的「重试」按钮
 * （Index.boot）仍 await 这同一个 Promise ⇒ Node 线程已经退出时，
 * 用户点多少次重试都只会立刻复现同一错误，只能整应用重启。
 * 原生层在 Node 线程退出时**特意复位**了启动闸门（motrixhost.cc:285-291），
 * ArkTS 这侧必须跟上。
 *
 * 只在"Node 线程确实已经不在跑"时才复位 —— 线程还活着时重复 start 会被原生层拒绝。
 *
 * @returns 是否发生了复位（调用方据此决定要不要重新取 start Promise）
 */
export function resetHostBootIfDead(): boolean {
  if (sharedHost === null || startPromise === null) {
    return false;
  }
  let running = false;
  try {
    running = sharedHost.isRunning();
  } catch (error) {
    const err = error as Error;
    hilog.warn(DOMAIN, TAG, 'resetHostBoot: isRunning 探测失败，按已退出处理: %{public}s', err.message);
  }
  if (running) {
    return false;
  }
  hilog.info(DOMAIN, TAG, 'resetHostBoot: 上次启动已失败且 Node 线程不在运行，允许重新启动');
  startPromise = null;
  return true;
}

export interface HostBootHandle {
  host: MotrixHost;
  start: Promise<StartOutcome>;
}