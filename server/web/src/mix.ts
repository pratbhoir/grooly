export const mix = <T>(l: T[]) => { for (let i = l.length - 1; i > 0; i--) { const j = Math.floor(Math.random() * (i + 1));[l[i], l[j]] = [l[j], l[i]] } return l }

// Shuffles so that the same artist does not play twice in a row, whenever there are enough
// others. At each step every song left has the same chance, except those of the artist just
// heard; an artist with more than half of what is left has to come now, or could not be kept apart.
export function apart<T extends { artistId: string }>(songs: T[], last = ''): T[] {
  const rest = [...songs], out: T[] = [], count = new Map<string, number>(), at = new Map<number, number>() // at: how many artists have that many songs left
  for (const s of songs) count.set(s.artistId, (count.get(s.artistId) ?? 0) + 1)
  for (const n of count.values()) at.set(n, (at.get(n) ?? 0) + 1)
  let most = Math.max(0, ...at.keys())
  while (rest.length) {
    while (most && !at.get(most)) most--
    let must = ''
    if (most * 2 > rest.length) for (const [k, n] of count) if (n === most && k !== last) { must = k; break }
    const fits = (s: T) => (must ? s.artistId === must : s.artistId !== last)
    let i = Math.floor(Math.random() * rest.length)
    for (let tries = 0; tries < 30 && !fits(rest[i]); tries++) i = Math.floor(Math.random() * rest.length)
    if (!fits(rest[i]) && (i = rest.findIndex(fits)) < 0) i = Math.floor(Math.random() * rest.length) // only this artist is left
    const s = rest[i], n = count.get(s.artistId)!
    rest[i] = rest[rest.length - 1]
    rest.pop()
    count.set(s.artistId, n - 1)
    at.set(n, at.get(n)! - 1)
    at.set(n - 1, (at.get(n - 1) ?? 0) + 1)
    out.push(s)
    last = s.artistId
  }
  return out
}
