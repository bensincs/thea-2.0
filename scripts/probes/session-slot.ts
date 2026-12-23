// An interrupted browser must not leave a session that finishes opening later.
// Keep ownership until both opening and closing have settled.
export class SessionSlot<T extends object> {
  private pending?: Promise<T>;
  private closing?: Promise<void>;
  private generation = 0;
  private released = new WeakMap<T, Promise<void>>();

  constructor(private readonly release: (resource: T) => Promise<void>) {}

  get busy() { return this.pending !== undefined || this.closing !== undefined; }

  private releaseOnce(resource: T): Promise<void> {
    let result = this.released.get(resource);
    if (!result) {
      result = Promise.resolve().then(() => this.release(resource));
      this.released.set(resource, result);
    }
    return result;
  }

  async open(create: () => Promise<T>): Promise<T> {
    if (this.busy) throw new Error("A session is already opening, open or closing.");
    const generation = this.generation;
    const pending = Promise.resolve().then(create);
    this.pending = pending;
    try {
      const resource = await pending;
      if (generation !== this.generation) {
        await this.releaseOnce(resource);
        throw new Error("Session opening was cancelled.");
      }
      return resource;
    } catch (error) {
      if (generation === this.generation && this.pending === pending) this.pending = undefined;
      throw error;
    }
  }

  close(): Promise<void> {
    if (this.closing) return this.closing;
    this.generation++;
    const pending = this.pending;
    if (!pending) return Promise.resolve();
    this.closing = Promise.resolve().then(async () => {
      // A failed open has no returned resource to release.
      const resource = await pending.catch(() => undefined);
      if (resource) await this.releaseOnce(resource);
    }).finally(() => {
      if (this.pending === pending) this.pending = undefined;
      this.closing = undefined;
    });
    return this.closing;
  }
}
