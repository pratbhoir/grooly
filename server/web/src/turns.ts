// Saves one choice at a time for each thing. When somebody changes their mind quickly the last choice
// wins, and if that one cannot be saved, what is shown goes back to what the server still has.
type Turn = { last: Promise<unknown>; n: number; sure: boolean }
export class Turns {
  #of = new Map<string, Turn>()
  async set(key: string, on: boolean, save: () => Promise<unknown>, show: (on: boolean) => void) {
    const t = this.#of.get(key) ?? { last: Promise.resolve(), n: 0, sure: !on }
    this.#of.set(key, t)
    const n = ++t.n, before = t.last
    show(on)
    const mine = (async () => {
      await before
      if (n !== t.n) return // changed again before it was sent
      try { await save(); t.sure = on } catch (e) {
        if (n !== t.n) return
        show(t.sure)
        throw e
      }
    })()
    t.last = mine.catch(() => {})
    try { await mine } finally { if (n === t.n) this.#of.delete(key) }
  }
}
