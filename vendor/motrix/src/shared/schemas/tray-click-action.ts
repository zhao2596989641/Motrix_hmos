import { z } from 'zod'

// HarmonyOS 移植（r76）：托盘左键单击行为。
//
// 上游没有这个设置——桌面端是平台固定的（macOS 左键弹菜单，Windows/Linux 左键切换
// 主窗口，见 src/main/platform/tray.ts 的 tray.on('click')）。
// 鸿蒙壳的左键行为由 quickOperation 决定：给 abilityName 会弹 StatusBarViewExtensionAbility
// 面板；给空串则交给 statusBarIconClick 事件（官方文档说明）。所以做成可选设置：
//   panel  = 打开托盘面板（默认，保持 r32 起的行为）
//   window = 直接打开 Motrix 主窗口
export const trayClickActionSchema = z.enum(['panel', 'window'])
export type TrayClickAction = z.infer<typeof trayClickActionSchema>
export const DEFAULT_TRAY_CLICK_ACTION: TrayClickAction = 'panel'
