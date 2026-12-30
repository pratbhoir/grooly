// The lines of a song's words, and how the two ways of writing them are put side by side.

export type Line = { at: number; text: string; was?: string } // was: the same line as written, under its English letters
export type Script = 'letters' | 'original' | 'both'

export function lines(text: string, timed: boolean): Line[] {
  if (!timed) return text ? text.split('\n').map((t) => ({ at: 0, text: t.trim() })) : []
  const off = +(/\[offset:\s*([+-]?\d+)\]/i.exec(text)?.[1] ?? 0), out: Line[] = []
  for (const l of text.split(/\r?\n/)) {
    const times = [...l.matchAll(/\[(\d{1,3}):(\d{2})(?:[.:](\d{1,3}))?\]/g)]
    const words = l.replace(/\[[^\]]*\]/g, '').replace(/<\d+:\d+(?:\.\d+)?>/g, '').trim()
    for (const m of times) out.push({ at: +m[1] * 60000 + +m[2] * 1000 + (m[3] ? +m[3].padEnd(3, '0') : 0) - off, text: words })
  }
  return out.sort((a, b) => a.at - b.at)
}

// Letters written by rules have the same lines as the original. Letters typed by a person may have
// more or fewer lines at slightly other times, so those are paired by time, and never by guesswork.
export function written(original: Line[], letters: Line[], timed: boolean, script: Script): Line[] {
  if (!letters.length || script === 'original') return original
  if (script === 'letters') return letters
  const under = (l: Line, was?: string): Line => (was && was !== l.text ? { ...l, was } : l)
  if (original.length === letters.length) return letters.map((l, i) => under(l, original[i].text))
  if (!timed) {
    const a = original.filter((l) => l.text), b = letters.filter((l) => l.text)
    if (a.length !== b.length) return letters
    let i = 0
    return letters.map((l) => (l.text ? under(l, a[i++].text) : l))
  }
  const used = new Set<number>()
  return letters.map((l) => {
    let best = -1, off = 1501
    if (l.text) original.forEach((o, i) => { const d = Math.abs(o.at - l.at); if (o.text && d < off && !used.has(i)) { best = i; off = d } })
    if (best < 0) return l
    used.add(best)
    return under(l, original[best].text)
  })
}
