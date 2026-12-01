/**
 * 在系统文件管理器中定位文件/打开文件（HarmonyOS 移植新增，r66）
 *
 * 【为什么单独成文件】
 * 这个能力现在有两处调用方，且它们的 context 类型不同：
 *   · 主窗口的 ArkTS 壳（`PlatformActions`）拿到的是 `UIAbilityContext`；
 *   · 托盘左键面板跑在 `StatusBarViewExtensionAbility` 里，拿到的是 `UIExtensionContext`。
 * 两边要打开的是**同一个**系统文件管理器，URI 规则也完全一样，所以把规则收敛在这里，
 * 避免两处各写一份、修了一处忘另一处。
 *
 * 【为什么用 `RevealHost` 而不是直接收 context】
 * ArkTS 对"联合类型上调用方法"很严格，`UIAbilityContext | UIExtensionContext` 直接调
 * `openLink` / `startAbility` 容易过不了编译。所以调用方各自把需要的两个能力包成一个
 * `RevealHost` 传进来，本文件只依赖这个结构，不碰 context 类型本身。
 *
 * 【r65 及以前为什么是坏的（真机点了没反应）】
 * 旧实现拼的是 `file://${encodeURI(绝对路径)}`，即 `file:///storage/Users/.../a.zip`。
 * 鸿蒙的 file URI 规则是 **`file://<bundleName>/<path>`** —— 少写属主包名，
 * 文件管理器解析不出这是谁的文件，于是 startAbility 静默失败，用户看到的就是"点了没反应"。
 *
 * 【正确做法（官方几条路，按优先级降级）】
 *   ① `openLink('filemanager://openDirectory', { parameters: { fileUri } })`
 *      —— API 12+ 官方推荐的"跳转到文件管理器并定位目录"入口；
 *   ② 显式 want 拉起文件管理器主 Ability，把 `fileUri` 放进 parameters；
 *   ③ 隐式 viewData want（老写法，给没有 ① ② 的旧版本兜底）。
 * 三条都失败才返回失败，由调用方 toast 出来 —— 绝不允许"静默无反应"。
 *
 * 【路径 → URI 的两条来源】
 *   优先 `fileUri.getUriFromPath(path)`（系统自己拼，最正确）；
 * 它对**沙箱外**的公共目录可能抛 14300002，因此失败时按官方格式手拼
 *   `file://<bundleName>/<path>`（bundleName 从 bundleManager 查自身，不写死）。
 */

import { bundleManager, OpenLinkOptions, Want } from '@kit.AbilityKit';
import { fileUri } from '@kit.CoreFileKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN = 0x0000;
const TAG = 'MOTRIX-FILE';

/** 文件管理器可能的应用包名（不同发行版/版本不同，按顺序尝试） */
const FILE_MANAGER_BUNDLES: string[] = [
  'com.huawei.hmos.filemanager',
  'com.ohos.filemanager',
];
/** 文件管理器被 `filemanager://` 深链拉起时入口 Ability 名（华为实现） */
const FILE_MANAGER_ABILITY = 'MainAbility';
/** 官方深链：定位到指定目录 */
const FILEMANAGER_OPEN_DIRECTORY = 'filemanager://openDirectory';

export interface ActionResult {
  ok: boolean;
  note: string;
}

/**
 * 宿主能力包：把"打开链接"和"起 Ability"两个动作抽象出来。
 * 调用方按自己的 context 类型构造，本文件只依赖这两个函数。
 */
export interface RevealHost {
  openLink: (link: string, options: OpenLinkOptions) => Promise<void>;
  startAbility: (want: Want) => Promise<void>;
}

function readBundleName(): string {
  try {
    const info: bundleManager.BundleInfo = bundleManager.getBundleInfoForSelfSync(0);
    return info.name;
  } catch (error) {
    hilog.warn(DOMAIN, TAG, '取包名失败: %{public}s', (error as BusinessError).message);
    return '';
  }
}

/**
 * 绝对路径 → 系统 file URI。
 *
 * 先问系统（getUriFromPath），再按官方格式手拼兜底。手拼时要把路径里需要转义的字符
 * 编码掉，但**保留路径分隔符 `/`**（否则文件管理器会把整条路径当成一个文件名）。
 */
export function toFileUri(path: string): string {
  if (path.length === 0) {
    return '';
  }
  try {
    const uri = fileUri.getUriFromPath(path);
    if (uri.length > 0) {
      return uri;
    }
  } catch (error) {
    hilog.warn(DOMAIN, TAG, 'getUriFromPath 失败，改手拼: %{public}s',
      (error as BusinessError).message);
  }
  const bundleName = readBundleName();
  if (bundleName.length === 0) {
    return '';
  }
  const encoded = path
    .split('/')
    .map((segment: string) => encodeURIComponent(segment))
    .join('/');
  return `file://${bundleName}${encoded.startsWith('/') ? '' : '/'}${encoded}`;
}

/** 取路径所在目录（用于"定位到文件"失败后退化为"打开所在目录"） */
export function dirnameOf(path: string): string {
  const slash = path.lastIndexOf('/');
  return slash > 0 ? path.slice(0, slash) : path;
}

/** ① 官方深链：filemanager://openDirectory + fileUri 参数 */
async function openViaDeepLink(host: RevealHost, uri: string): Promise<ActionResult> {
  try {
    const options: OpenLinkOptions = { parameters: { fileUri: uri } };
    await host.openLink(FILEMANAGER_OPEN_DIRECTORY, options);
    return { ok: true, note: '已打开文件管理器' };
  } catch (error) {
    const err = error as BusinessError;
    hilog.warn(DOMAIN, TAG, 'openLink 失败: %{public}s', err.message);
    return { ok: false, note: err.message };
  }
}

/** ② 显式 want：直接点名文件管理器主 Ability，fileUri 走 parameters */
async function openViaExplicitWant(host: RevealHost, uri: string): Promise<ActionResult> {
  let lastNote = '';
  for (const bundleName of FILE_MANAGER_BUNDLES) {
    const want: Want = {
      bundleName: bundleName,
      abilityName: FILE_MANAGER_ABILITY,
      parameters: { fileUri: uri },
    };
    try {
      await host.startAbility(want);
      return { ok: true, note: `已打开文件管理器（${bundleName}）` };
    } catch (error) {
      lastNote = (error as BusinessError).message;
      hilog.warn(DOMAIN, TAG, 'startAbility(%{public}s) 失败: %{public}s',
        bundleName, lastNote);
    }
  }
  return { ok: false, note: lastNote };
}

/** ③ 隐式 viewData want：给没有深链入口的旧版本兜底 */
async function openViaViewData(host: RevealHost, uri: string): Promise<ActionResult> {
  const want: Want = {
    action: 'ohos.want.action.viewData',
    uri: uri,
    entities: ['entity.system.default'],
  };
  try {
    await host.startAbility(want);
    return { ok: true, note: '已打开文件管理器' };
  } catch (error) {
    const err = error as BusinessError;
    hilog.warn(DOMAIN, TAG, 'viewData 失败: %{public}s', err.message);
    return { ok: false, note: err.message };
  }
}

/** 依次尝试三条通道，返回第一个成功的 */
async function openFileManager(host: RevealHost, uri: string): Promise<ActionResult> {
  if (uri.length === 0) {
    return { ok: false, note: '无法生成文件 URI' };
  }
  const deepLink = await openViaDeepLink(host, uri);
  if (deepLink.ok) {
    return deepLink;
  }
  const explicit = await openViaExplicitWant(host, uri);
  if (explicit.ok) {
    return explicit;
  }
  const viewData = await openViaViewData(host, uri);
  if (viewData.ok) {
    return viewData;
  }
  return { ok: false, note: `无法打开文件管理器（${viewData.note}）` };
}

/**
 * 在文件管理器中显示给定路径。
 *
 * 优先按"文件"定位（多数文件管理器会选中它）；若调用直接失败，再退化为"打开所在目录"
 * —— 用户至少能自己找到文件，而不是点了没反应。
 */
export async function revealInFolder(host: RevealHost, path: string): Promise<ActionResult> {
  if (path.length === 0) {
    return { ok: false, note: '空路径' };
  }
  const withFile = await openFileManager(host, toFileUri(path));
  if (withFile.ok) {
    return withFile;
  }
  const directory = dirnameOf(path);
  if (directory === path) {
    return withFile;
  }
  const withDir = await openFileManager(host, toFileUri(directory));
  if (withDir.ok) {
    return withDir;
  }
  return { ok: false, note: `无法打开文件管理器（${withDir.note}）` };
}

/**
 * 用系统默认应用打开文件。
 *
 * 注意此处**不能**用 `file://` 手拼：打开文件走的是隐式 viewData want，
 * 系统要按 uri 的后缀/type 匹配应用，URI 必须带属主包名（同 reveal 的规则）。
 */
export async function openFileWithDefaultApp(
  host: RevealHost,
  path: string,
  mime: string
): Promise<ActionResult> {
  if (path.length === 0) {
    return { ok: false, note: '空路径' };
  }
  const want: Want = {
    action: 'ohos.want.action.viewData',
    uri: toFileUri(path),
    type: mime,
  };
  try {
    await host.startAbility(want);
    return { ok: true, note: '已打开文件' };
  } catch (error) {
    const err = error as BusinessError;
    hilog.warn(DOMAIN, TAG, '打开文件失败: %{public}s', err.message);
    return { ok: false, note: err.message };
  }
}
