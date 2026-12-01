import WebSocket from 'ws'

type MessageHandler = (data: string) => void
type CloseHandler = (code: number, reason: string) => void
type ErrorHandler = (err: Error) => void

/** 端侧：对端可能接了 TCP 却迟迟不回 101，握手必须自带超时（r65）。 */
const HANDSHAKE_TIMEOUT_MS = 8_000

export class WebSocketTransport {
  private ws: WebSocket | null = null
  /** 正在握手、还没 open 的 socket（r65：disconnect 期间也要能取消） */
  private pendingWs: WebSocket | null = null
  private connected = false
  /**
   * 连接代际（r65）。
   *
   * 为什么需要：旧 socket 的 `close` / `error` 回调可能**迟到**（端侧子进程与网络
   * 事件都会延迟），如果不校验代际就会把"新连接已经连上"的状态清成断开，
   * 之后 `connect()` 直接报 already connected / 或状态显示已断开但实际可用。
   */
  private epoch = 0

  private messageHandler: MessageHandler | null = null
  private closeHandler: CloseHandler | null = null
  private errorHandler: ErrorHandler | null = null

  connect(url: string): Promise<void> {
    if (this.connected) {
      return Promise.reject(new Error('WebSocket is already connected'))
    }

    return new Promise<void>((resolve, reject) => {
      const myEpoch = ++this.epoch
      const isCurrent = (): boolean => this.epoch === myEpoch
      let ws: WebSocket
      try {
        ws = new WebSocket(url)
      } catch (err) {
        reject(err instanceof Error ? err : new Error(String(err)))
        return
      }
      this.pendingWs = ws

      let settled = false
      const timer = setTimeout(() => {
        if (settled) return
        settled = true
        try {
          ws.terminate()
        } catch {
          // 已经断开
        }
        if (this.pendingWs === ws) this.pendingWs = null
        reject(new Error(`WebSocket handshake timed out after ${HANDSHAKE_TIMEOUT_MS}ms`))
      }, HANDSHAKE_TIMEOUT_MS)

      const settleOk = () => {
        if (settled) return
        settled = true
        clearTimeout(timer)
        resolve()
      }
      const settleErr = (err: Error) => {
        if (settled) return
        settled = true
        clearTimeout(timer)
        reject(err)
      }

      ws.on('open', () => {
        if (!isCurrent()) {
          // 这次连接已经被新的 connect()/disconnect() 取代，直接丢弃
          try {
            ws.terminate()
          } catch {
            // ignore
          }
          return
        }
        clearTimeout(timer)
        this.ws = ws
        this.pendingWs = null
        this.connected = true
        settleOk()
      })

      ws.on('error', (err: Error) => {
        if (!isCurrent()) return
        if (!this.connected) {
          settleErr(err)
          return
        }
        this.errorHandler?.(err)
      })

      ws.on('message', (data: unknown) => {
        if (!isCurrent()) return
        this.messageHandler?.(String(data))
      })

      ws.on('close', (code: number, reason: Buffer) => {
        // ★ 只处理"当前代际"的连接：旧连接迟到的 close 不能把新连接的状态清掉。
        if (!isCurrent()) return
        this.connected = false
        if (this.ws === ws) this.ws = null
        if (this.pendingWs === ws) this.pendingWs = null
        settleErr(new Error(`WebSocket closed during handshake (code ${code})`))
        this.closeHandler?.(code, reason.toString())
      })
    })
  }

  disconnect(): void {
    // 让所有在飞/在连的回调失效（包括正在握手的那个）
    this.epoch += 1
    const pending = this.pendingWs
    this.pendingWs = null
    if (pending) {
      try {
        pending.removeAllListeners()
        pending.terminate()
      } catch {
        // 可能已经断开
      }
    }
    const ws = this.ws
    this.ws = null
    this.connected = false
    if (!ws) return
    try {
      ws.removeAllListeners()
      ws.close()
    } catch {
      // ignore
    }
  }

  isConnected(): boolean {
    return this.connected
  }

  send(data: string): void {
    if (!this.ws || !this.connected) {
      throw new Error('WebSocket is not connected')
    }
    this.ws.send(data)
  }

  onMessage(handler: MessageHandler): void {
    this.messageHandler = handler
  }

  onClose(handler: CloseHandler): void {
    this.closeHandler = handler
  }

  onError(handler: ErrorHandler): void {
    this.errorHandler = handler
  }
}