/**
 * 平台动作服务（HarmonyOS 移植新增）
 *
 * 为什么需要它：上游 server 模式没有实现 `command:revealInFolder` / `command:openTaskFile`
 * （那两条在 Electron 版走主进程），所以任务右键菜单里「在文件夹中显示」点了没反应。
 * 我们的 ArkWeb 壳里能拿到任务和路径信息，因此由 **ArkTS 侧**接管这两个动作：
 *   渲染层（打过补丁的 dist/renderer-web）把请求转成 `motrix://action/...` 的 URL 变化，
 *   壳里在 `onLoadIntercept` / `onPageBegin` 里捕获并调用系统能力。
 *
 * 设计原则：
 *   · 只处理 `motrix-action://` 这个私有 scheme，其他一切都放行给 Web 正常加载；
 *   · 全部能力失败只 toast 提示，不抛异常、不影响页面；
 *   · 不引入新的权限要求（want + startAbility 都是普通应用可用）。
 */

import { common, OpenLinkOptions, Want } from '@kit.AbilityKit';
import { promptAction } from '@kit.ArkUI';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import {
  ActionResult,
  openFileWithDefaultApp,
  RevealHost,
  revealInFolder,
} from './FileReveal';

const DOMAIN = 0x0000;
const TAG = 'MOTRIX-ACTION';

/** 我们自定义的动作前缀：motrix-action://reveal?path=... */
export const MOTRIX_ACTION_SCHEME = 'motrix-action://';

export { ActionResult };

/**
 * 解析动作 URL。
 *
 * 格式约定（全部用 encodeURIComponent 编码参数）：
 *   motrix-action://reveal?path=<绝对路径>     —— 在系统文件管理器中显示
 *   motrix-action://open?path=<绝对路径>       —— 用默认应用打开文件
 *   motrix-action://external?url=<http(s) URL> —— 用系统浏览器打开外链
 */
export class PlatformActions {
  private readonly context: common.UIAbilityContext;
  /** 拖动窗口的回调（由页面注入，避免这里再依赖 window API） */
  private onDragRequest: (() => void) | null = null;

  constructor(context: common.UIAbilityContext) {
    this.context = context;
  }

  /** 注册"拖动窗口"回调（沉浸式拖拽条触发） */
  setDragHandler(handler: () => void): void {
    this.onDragRequest = handler;
  }

  /** 如果 url 是我们的私有动作，就执行并返回 true（调用方据此决定是否拦截） */
  handleIfAction(url: string): boolean {
    if (url.indexOf(MOTRIX_ACTION_SCHEME) !== 0) {
      return false;
    }
    let action = '';
    let params = '';
    const rest = url.slice(MOTRIX_ACTION_SCHEME.length);
    const queryAt = rest.indexOf('?');
    if (queryAt >= 0) {
      action = rest.slice(0, queryAt);
      params = rest.slice(queryAt + 1);
    } else {
      action = rest;
    }
    const args = this.parseQuery(params);
    hilog.info(DOMAIN, TAG, 'action=%{public}s args=%{public}s', action, JSON.stringify(args));

    if (action === 'drag') {
      const handler = this.onDragRequest;
      if (handler !== null) {
        handler();
      }
    } else if (action === 'reveal') {
      // ★ r65：失败必须让用户看见。原来 `void` 掉 ActionResult —— 路径不存在 /
      // 文件管理器不接受 file:// / 权限不足时，用户点了"在文件夹中显示"毫无反应，
      // 也没有任何可见日志（hilog 用户看不到）。
      // ★ r66：真正的坏因是 URI 拼错（少了属主包名），实现已挪到 FileReveal.ets。
      this.notifyIfFailed(revealInFolder(this.host(), args.path ?? ''), '无法在文件管理器中显示');
    } else if (action === 'open') {
      const target = args.path ?? '';
      this.notifyIfFailed(
        openFileWithDefaultApp(this.host(), target, this.guessMime(target)),
        '无法打开该文件'
      );
    } else if (action === 'external') {
      this.notifyIfFailed(this.openExternal(args.url ?? ''), '无法打开外部链接');
    } else if (action === 'autostart') {
      void this.openAutoStartupSettings();
    } else {
      hilog.warn(DOMAIN, TAG, 'unknown action %{public}s', action);
    }
    return true;
  }

  /**
   * 动作失败时弹一条系统 toast（r65）。
   *
   * 为什么不走渲染层回执：`motrix-action://` 是 iframe 单向触发，没有回调通道；
   * 而"点了按钮却毫无反应"是最难受的体验 —— 直接用壳层的 promptAction 告诉用户就够了。
   */
  private notifyIfFailed(pending: Promise<ActionResult>, label: string): void {
    pending
      .then((result: ActionResult) => {
        if (result.ok) {
          return;
        }
        hilog.warn(DOMAIN, TAG, '%{public}s: %{public}s', label, result.note);
        try {
          promptAction.showToast({ message: label, duration: 2200 });
        } catch (error) {
          // toast 失败不影响主流程
        }
      })
      .catch((error: Error) => {
        hilog.warn(DOMAIN, TAG, '%{public}s threw: %{public}s', label, error.message);
        try {
          promptAction.showToast({ message: label, duration: 2200 });
        } catch (toastError) {
          // 忽略
        }
      });
  }

  /**
   * 在系统文件管理器中显示文件/目录。
   *
   * r66 起实现挪到 `FileReveal.ets`（托盘面板是另一个进程、另一种 context，
   * 两边必须用同一套 URI 规则）。这里保留同名方法只为兼容旧调用点。
   */
  async revealInFolder(path: string): Promise<ActionResult> {
    return revealInFolder(this.host(), path);
  }

  /** 用系统默认应用打开文件（r66：实现同上，修正了 URI 缺属主包名的问题） */
  async openFile(path: string): Promise<ActionResult> {
    return openFileWithDefaultApp(this.host(), path, this.guessMime(path));
  }

  /** 把 UIAbilityContext 适配成 FileReveal 需要的两个能力 */
  private host(): RevealHost {
    return {
      openLink: (link: string, options: OpenLinkOptions): Promise<void> => {
        return this.context.openLink(link, options);
      },
      startAbility: (want: Want): Promise<void> => {
        return this.context.startAbility(want);
      },
    };
  }

  /** 用系统浏览器打开 http(s) 外链 */
  async openExternal(url: string): Promise<ActionResult> {
    if (!/^(https?|mailto):/i.test(url)) {
      return { ok: false, note: `不支持的协议：${url}` };
    }
    const want: Want = {
      action: 'ohos.want.action.viewData',
      uri: url,
      entities: ['entity.system.browsable'],
    };
    return this.startWant(want, '打开链接');
  }

  /**
   * 打开系统设置里的「应用启动管理」附近页面（开机自启只能由用户在那里手动打开）。
   *
   * 【为什么不能一键开启】`autoStartupManager` 只提供查询（getAutoStartupStatusForSelf /
   * isAutoStartupSupported），没有"设置为自启"的三方接口；设置页里也没有公开
   * 「应用启动管理」的 uri。所以这里按"最接近、用户能自己找到"的顺序降级：
   *   ① 应用详情页（application_info_entry + pushParams 包名）
   *   ② 应用与元服务（application_and_service_settings）
   *   ③ 设置首页
   * 任一步 startAbility 成功即返回；全失败时给调用方一句错误说明。
   */
  async openAutoStartupSettings(): Promise<ActionResult> {
    const bundleName = this.context.abilityInfo.bundleName;
    const settingsBundle = 'com.huawei.hmos.settings';
    const settingsAbility = 'com.huawei.hmos.settings.MainAbility';
    const candidates: Want[] = [
      {
        bundleName: settingsBundle,
        abilityName: settingsAbility,
        uri: 'application_info_entry',
        parameters: { pushParams: bundleName },
      },
      {
        bundleName: settingsBundle,
        abilityName: settingsAbility,
        uri: 'application_and_service_settings',
      },
      {
        bundleName: settingsBundle,
        abilityName: settingsAbility,
      },
    ];
    let lastNote = '';
    for (const want of candidates) {
      const result = await this.startWant(want, '系统设置');
      if (result.ok) {
        hilog.info(DOMAIN, TAG, 'autostart settings opened via %{public}s',
          want.uri !== undefined ? want.uri : '(home)');
        return { ok: true, note: '已打开系统设置' };
      }
      lastNote = result.note;
    }
    return { ok: false, note: `无法打开系统设置（${lastNote}）` };
  }

  // ── 内部 ──────────────────────────────────────────────────────────────────

  private startWant(want: Want, label: string): Promise<ActionResult> {
    return new Promise((resolve) => {
      try {
        this.context.startAbility(want)
          .then(() => {
            hilog.info(DOMAIN, TAG, '%{public}s launched: %{public}s', label, JSON.stringify(want));
            resolve({ ok: true, note: `${label}已打开` });
          })
          .catch((error: BusinessError) => {
            hilog.warn(DOMAIN, TAG, '%{public}s failed: %{public}s', label, error.message);
            resolve({ ok: false, note: error.message });
          });
      } catch (error) {
        const err = error as BusinessError;
        hilog.warn(DOMAIN, TAG, '%{public}s threw: %{public}s', label, err.message);
        resolve({ ok: false, note: err.message });
      }
    });
  }

  /** 粗略的 MIME 推断：鸿蒙的默认应用匹配对 type 比较宽容，给 application/octet-stream 也能打开 */
  private guessMime(path: string): string {
    const dot = path.lastIndexOf('.');
    if (dot < 0) {
      return 'application/octet-stream';
    }
    const ext = path.slice(dot + 1).toLowerCase();
    const table: Record<string, string> = {
      'tgz': 'application/gzip',
      'gz': 'application/gzip',
      'zip': 'application/zip',
      '7z': 'application/x-7z-compressed',
      'rar': 'application/vnd.rar',
      'mp4': 'video/mp4',
      'mkv': 'video/x-matroska',
      'mp3': 'audio/mpeg',
      'flac': 'audio/flac',
      'pdf': 'application/pdf',
      'png': 'image/png',
      'jpg': 'image/jpeg',
      'iso': 'application/x-iso9660-image',
      'torrent': 'application/x-bittorrent',
    };
    return table[ext] ?? 'application/octet-stream';
  }

  private parseQuery(query: string): Record<string, string> {
    const result: Record<string, string> = {};
    if (query.length === 0) {
      return result;
    }
    for (const pair of query.split('&')) {
      const eq = pair.indexOf('=');
      if (eq < 0) {
        continue;
      }
      const key = decodeURIComponent(pair.slice(0, eq));
      const value = decodeURIComponent(pair.slice(eq + 1));
      if (key.length > 0) {
        result[key] = value;
      }
    }
    return result;
  }
}