/**
 * Runs an async tick on a self-adjusting schedule. The tick returns the delay
 * until the next run, so a poller can speed up while things change and back
 * off when they do not. Ticks never overlap; a kick() during a tick runs the
 * next one immediately afterwards.
 */
export class PeriodicPoller {
  private tickFn: () => Promise<number>;
  private timer: number = -1;
  private running: boolean = false;
  private inFlight: boolean = false;
  private kicked: boolean = false;
  private defaultDelay: number = 1000;

  constructor(tick: () => Promise<number>) {
    this.tickFn = tick;
  }

  start(defaultDelay: number): void {
    this.defaultDelay = defaultDelay;
    if (this.running) {
      return;
    }
    this.running = true;
    this.schedule(defaultDelay);
  }

  stop(): void {
    this.running = false;
    this.kicked = false;
    if (this.timer !== -1) {
      clearTimeout(this.timer);
      this.timer = -1;
    }
  }

  get isRunning(): boolean {
    return this.running;
  }

  /** Requests a run as soon as possible. */
  kick(): void {
    if (!this.running) {
      return;
    }
    if (this.inFlight) {
      this.kicked = true;
      return;
    }
    if (this.timer !== -1) {
      clearTimeout(this.timer);
      this.timer = -1;
    }
    this.run();
  }

  private schedule(delay: number): void {
    if (!this.running) {
      return;
    }
    if (this.timer !== -1) {
      clearTimeout(this.timer);
    }
    this.timer = setTimeout(() => {
      this.timer = -1;
      this.run();
    }, Math.max(0, delay));
  }

  private async run(): Promise<void> {
    if (!this.running || this.inFlight) {
      return;
    }
    this.inFlight = true;
    this.kicked = false;
    let next = this.defaultDelay;
    try {
      next = await this.tickFn();
    } catch (e) {
      next = this.defaultDelay;
    }
    this.inFlight = false;
    if (!this.running) {
      return;
    }
    if (this.kicked) {
      this.kicked = false;
      next = 0;
    }
    this.schedule(next);
  }
}
