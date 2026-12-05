const DEFAULT_INPUT_BATCH_DELAY_MS: number = 32;

/** Coalesce short printable key bursts while sending terminal control sequences immediately. */
export class TerminalInputBatcher {
  private readonly send: (text: string) => void;
  private readonly delayMs: number;
  private pendingText: string = '';
  private timer: number = -1;
  private disposed: boolean = false;

  constructor(send: (text: string) => void, delayMs: number = DEFAULT_INPUT_BATCH_DELAY_MS) {
    this.send = send;
    this.delayMs = Math.max(0, delayMs);
  }

  enqueue(text: string): void {
    if (text.length === 0 || this.disposed) return;
    if (containsTerminalControl(text)) {
      this.flush();
      this.send(text);
      return;
    }
    this.pendingText += text;
    if (this.timer < 0) {
      this.timer = setTimeout((): void => {
        this.timer = -1;
        this.flushPending();
      }, this.delayMs);
    }
  }

  flush(): void {
    if (this.timer >= 0) clearTimeout(this.timer);
    this.timer = -1;
    this.flushPending();
  }

  dispose(): void {
    this.flush();
    this.disposed = true;
  }

  private flushPending(): void {
    if (this.pendingText.length === 0) return;
    const text: string = this.pendingText;
    this.pendingText = '';
    this.send(text);
  }
}

function containsTerminalControl(text: string): boolean {
  for (let index = 0; index < text.length; index++) {
    if (text.charCodeAt(index) < 0x20) return true;
  }
  return false;
}
