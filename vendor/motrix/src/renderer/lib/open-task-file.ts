import { toast } from '@renderer/components/ui/toast'
import { FnosHostRequiredError } from '@renderer/platform/fnos'
import { ErrorCode } from '@shared/errors'
import { Commands } from '@shared/protocol/commands'
import { TransportError } from '@shared/protocol/errors'
import type { TFunction } from 'i18next'
import {
  openPathWithHost,
  revealPathInHost,
  supportsHostFileActions,
} from './platform-actions'
import { transport } from './transport'

/** Shared failure presentation for the context menu and task inspector. */
export async function openTaskFile(
  taskId: string,
  t: TFunction,
  diskPath?: string
): Promise<void> {
  // HarmonyOS 移植：server 模式没有 command:openTaskFile，改由原生壳打开文件。
  // diskPath 由调用方传入（任务对象上有），拿不到就退回 IPC（其他宿主行为不变）。
  if (diskPath && supportsHostFileActions()) {
    openPathWithHost(diskPath)
    return
  }
  try {
    await transport.invoke(Commands.OpenTaskFile, { taskId })
  } catch (error) {
    toast.add({
      title: t('panel.downloads.action.openFileFailed'),
      description:
        error instanceof FnosHostRequiredError
          ? error.message
          : t(
              error instanceof TransportError &&
                error.code === ErrorCode.TaskOpenAppFailed
                ? 'panel.downloads.action.openFileAppFailed'
                : 'panel.downloads.action.openFileFailedHint'
            ),
      type: 'error',
    })
  }
}

export async function revealTaskFolder(
  task: { id: string; name: string; diskPath?: string; finalPath?: string },
  t: TFunction
): Promise<void> {
  // HarmonyOS 移植：同上，交给原生壳。
  //
  // r66：原来只认 `diskPath`，于是**已完成的任务点"在文件夹中显示"什么都不发生**
  // —— 完成时 `.motrix` 半成品被 rename 成最终文件，部分流程里 `diskPath` 会被清空，
  // 而 `canRevealTaskFolder` 在菜单渲染阶段读的又是 `diskPath`，两边一起落空。
  // 现在按 finalPath → diskPath 取"权威路径"：finalPath 是最终落盘位置，
  // diskPath 只在下载中/中止时才有意义。
  const target = task.finalPath || task.diskPath
  if (target && supportsHostFileActions()) {
    revealPathInHost(target)
    return
  }
  try {
    await transport.invoke(Commands.RevealInFolder, { taskId: task.id })
  } catch (error) {
    toast.add({
      title: t('panel.downloads.action.singleTaskFailed', {
        name: task.name,
        reason: error instanceof Error ? error.message : String(error),
      }),
      type: 'error',
    })
  }
}
