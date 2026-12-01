import { execFile } from 'node:child_process'
import { readFile, readdir, readlink } from 'node:fs/promises'
import path from 'node:path'

export interface InspectedProcess {
  pid: number
  name: string
  executablePath: string | null
  commandLine: string | null
}

/** 端侧：execFile 在"上一个子进程刚被强杀"之后可能永不回调，探测必须自带超时。 */
const INSPECT_EXEC_TIMEOUT_MS = 3_000

function execForOutput(file: string, args: string[]): Promise<string> {
  return new Promise((resolve, reject) => {
    let settled = false
    let timer: ReturnType<typeof setTimeout> | null = null
    const settle = (fn: () => void) => {
      if (settled) return
      settled = true
      if (timer !== null) {
        clearTimeout(timer)
        timer = null
      }
      fn()
    }
    const child = execFile(
      file,
      args,
      { encoding: 'utf8' },
      (error, stdout) => {
        if (error) {
          settle(() => reject(error))
          return
        }
        settle(() => resolve(String(stdout).trim()))
      }
    )
    timer = setTimeout(() => {
      settle(() => reject(new Error(`timed out: ${file} (${INSPECT_EXEC_TIMEOUT_MS}ms)`)))
      try {
        child.kill('SIGKILL')
      } catch {
        // 进程可能已退出
      }
    }, INSPECT_EXEC_TIMEOUT_MS)
  })
}

export function parseLsofPid(output: string): number | null {
  const match = output.match(/^p(\d+)$/m)
  if (!match) return null
  const pid = Number(match[1])
  return Number.isSafeInteger(pid) && pid > 0 ? pid : null
}

export function parseSsPid(output: string): number | null {
  const match = output.match(/pid=(\d+)/)
  if (!match) return null
  const pid = Number(match[1])
  return Number.isSafeInteger(pid) && pid > 0 ? pid : null
}

export function parseNetstatPid(output: string, port: number): number | null {
  for (const line of output.split(/\r?\n/)) {
    const columns = line.trim().split(/\s+/)
    if (columns.length < 5) continue
    if (columns[0]?.toUpperCase() !== 'TCP') continue
    if (columns[3]?.toUpperCase() !== 'LISTENING') continue
    const local = columns[1] ?? ''
    if (!local.endsWith(`:${port}`)) continue
    const pid = Number(columns[4])
    if (Number.isSafeInteger(pid) && pid > 0) return pid
  }
  return null
}

export class Aria2ProcessInspector {
  constructor(private readonly platform: NodeJS.Platform = process.platform) {}

  async inspectListeningPort(port: number): Promise<InspectedProcess | null> {
    const pid = await this.findListeningPid(port)
    if (pid === null) return null
    return this.inspectPid(pid)
  }

  async inspectPid(pid: number): Promise<InspectedProcess | null> {
    if (!Number.isSafeInteger(pid) || pid <= 0) return null

    if (this.platform === 'win32') {
      return this.inspectWindowsProcess(pid)
    }
    if (this.platform === 'linux') {
      return this.inspectLinuxProcess(pid)
    }
    return this.inspectPosixProcess(pid)
  }

  isAlive(pid: number): boolean {
    if (!Number.isSafeInteger(pid) || pid <= 0) return false
    try {
      process.kill(pid, 0)
      return true
    } catch {
      return false
    }
  }

  forceTerminate(pid: number): void {
    if (!Number.isSafeInteger(pid) || pid <= 0 || pid === process.pid) {
      throw new Error('Refusing to terminate an invalid or current process')
    }
    process.kill(pid, 'SIGKILL')
  }

  private async findListeningPid(port: number): Promise<number | null> {
    if (this.platform === 'win32') {
      try {
        return parseNetstatPid(
          await execForOutput('netstat.exe', ['-ano', '-p', 'tcp']),
          port
        )
      } catch {
        return null
      }
    }

    // 端侧修复（r65）：OpenHarmony 上 `lsof` 是 toybox 版（只有 [-lt] [-p] [FILE]，
    // 没有 -i/-n/-P/-s/-F 这些选项，传过去直接 Unknown option），`ss` 根本不存在，
    // 而这里原来的写法在非 linux 平台会直接 return null ⇒ 进程探测恒失效，
    // 连带"强制终止/端口占用者"这些诊断能力全部不可用。
    // 改用 /proc 反查：读 /proc/net/tcp{,6} 拿 LISTEN 端口的 socket inode，
    // 再扫 /proc/<pid>/fd 的 socket:[inode] 链接 —— 纯文件操作，不 spawn 进程。
    try {
      const viaProc = await this.findListeningPidViaProc(port)
      if (viaProc !== null) return viaProc
    } catch {
      // /proc 不可用就继续走下面的命令兜底
    }

    try {
      return parseLsofPid(
        await execForOutput('lsof', [
          '-nP',
          `-iTCP:${port}`,
          '-sTCP:LISTEN',
          '-Fp',
        ])
      )
    } catch {
      if (this.platform !== 'linux') return null
    }

    try {
      return parseSsPid(
        await execForOutput('ss', ['-ltnp', `sport = :${port}`])
      )
    } catch {
      return null
    }
  }

  /**
   * 用 /proc 反查监听指定端口的进程 PID（r65，OpenHarmony 上的主路径）。
   *
   * 原理：
   *  1. `/proc/net/tcp`（IPv4）与 `/proc/net/tcp6`（IPv6）每行的第 2 列是
   *     `local_address:PORT_HEX`，第 4 列是 TCP 状态（`0A` = LISTEN），
   *     第 10 列是 socket inode；
   *  2. 遍历 `/proc/<pid>/fd/*`，找 `socket:[<inode>]` 的符号链接。
   *
   * 权限：应用域只能看到自己（同 uid）的进程与 fd —— 而 aria2 正是本应用的
   * 子进程，所以这条路对本场景是够的。读不到的进程直接跳过，不报错。
   */
  private async findListeningPidViaProc(port: number): Promise<number | null> {
    const hexPort = port.toString(16).toUpperCase().padStart(4, '0')
    const inodes = new Set<string>()
    for (const file of ['/proc/net/tcp', '/proc/net/tcp6']) {
      try {
        const text = await readFile(file, 'utf8')
        for (const line of text.split('\n').slice(1)) {
          const cols = line.trim().split(/\s+/)
          if (cols.length < 10) continue
          const local = cols[1] ?? ''
          const colon = local.lastIndexOf(':')
          if (colon < 0) continue
          if (local.slice(colon + 1).toUpperCase() !== hexPort) continue
          if ((cols[3] ?? '').toUpperCase() !== '0A') continue
          const inode = cols[9] ?? ''
          if (inode.length > 0 && inode !== '0') inodes.add(inode)
        }
      } catch {
        // 该协议族不可用（例如没开 IPv6）
      }
    }
    if (inodes.size === 0) return null

    let entries: string[] = []
    try {
      entries = await readdir('/proc')
    } catch {
      return null
    }
    const candidates: number[] = []
    for (const entry of entries) {
      const pid = Number(entry)
      if (!Number.isSafeInteger(pid) || pid <= 0) continue
      candidates.push(pid)
    }
    for (const pid of candidates) {
      let fds: string[] = []
      try {
        fds = await readdir(`/proc/${pid}/fd`)
      } catch {
        // 进程已退出 / 无权访问
        continue
      }
      for (const fd of fds) {
        try {
          const link = await readlink(`/proc/${pid}/fd/${fd}`)
          const match = /^socket:\[(\d+)\]$/.exec(link)
          if (match !== null && inodes.has(match[1] as string)) {
            return pid
          }
        } catch {
          // 单个 fd 读不到就跳过
        }
      }
    }
    return null
  }

  private async inspectLinuxProcess(pid: number): Promise<InspectedProcess> {
    const [executablePath, commandLine] = await Promise.all([
      readlink(`/proc/${pid}/exe`).catch(() => null),
      readFile(`/proc/${pid}/cmdline`)
        .then((value) => value.toString().replaceAll('\0', ' ').trim())
        .catch(() => null),
    ])
    return {
      pid,
      name:
        (executablePath ? path.basename(executablePath) : null) ??
        this.commandName(commandLine),
      executablePath,
      commandLine,
    }
  }

  private async inspectPosixProcess(pid: number): Promise<InspectedProcess> {
    const [executablePath, commandLine] = await Promise.all([
      execForOutput('ps', ['-p', String(pid), '-o', 'comm=']).catch(() => null),
      execForOutput('ps', ['-p', String(pid), '-o', 'args=']).catch(() => null),
    ])
    return {
      pid,
      name:
        (executablePath ? path.basename(executablePath) : null) ??
        this.commandName(commandLine),
      executablePath,
      commandLine,
    }
  }

  private async inspectWindowsProcess(pid: number): Promise<InspectedProcess> {
    const script = [
      `Get-CimInstance Win32_Process -Filter 'ProcessId = ${pid}'`,
      'Select-Object Name,ExecutablePath,CommandLine',
      'ConvertTo-Json -Compress',
    ].join(' | ')
    try {
      const output = await execForOutput('powershell.exe', [
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        script,
      ])
      const parsed = JSON.parse(output) as {
        Name?: string
        ExecutablePath?: string | null
        CommandLine?: string | null
      }
      return {
        pid,
        name: parsed.Name || this.commandName(parsed.CommandLine ?? null),
        executablePath: parsed.ExecutablePath ?? null,
        commandLine: parsed.CommandLine ?? null,
      }
    } catch {
      return {
        pid,
        name: 'unknown',
        executablePath: null,
        commandLine: null,
      }
    }
  }

  private commandName(commandLine: string | null): string {
    if (!commandLine) return 'unknown'
    const first = commandLine.match(/^"([^"]+)"|^(\S+)/)
    const value = first?.[1] ?? first?.[2]
    return value ? path.basename(value) : 'unknown'
  }
}
