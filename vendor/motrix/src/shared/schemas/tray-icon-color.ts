import { z } from 'zod'

// Explicit colors describe the artwork, not the panel background.
// HarmonyOS 移植（r75）：新增 'colorful'（彩色图标）。鸿蒙的 StatusBarIcon 可以直接显示
// 彩色图片（Clash Verge / 上游 Windows 托盘都这么做），不限于单色；这个值只在鸿蒙壳的
// UI 里出现，用于选上游自带的彩色 Motrix 托盘图标。
export const trayIconColorSchema = z.enum(['auto', 'light', 'dark', 'colorful'])
export type TrayIconColor = z.infer<typeof trayIconColorSchema>
export const DEFAULT_TRAY_ICON_COLOR: TrayIconColor = 'auto'
