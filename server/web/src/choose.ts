// Which songs of the review a choice in Clean up covers. A song that fits two choices is counted once.
export type Passable = { id: string; state: 'check' | 'sure' | 'none'; unlikely: boolean; folder: string }
export type Choice = { unlikely: boolean; none: boolean; all: boolean; folder: string }

export const inside = (dir: string, folder: string) => dir === folder || (dir.startsWith(folder) && /[\\/]/.test(folder.endsWith('/') || folder.endsWith('\\') ? folder.slice(-1) : dir[folder.length]))

export const chosen = (l: Passable[], c: Choice) =>
  l.filter((s) => (c.unlikely && s.unlikely) || (c.none && s.state === 'none') || (c.all && s.state !== 'none') || (!!c.folder && inside(s.folder, c.folder))).map((s) => s.id)

// The last two parts of a path say enough, unless two folders would then read the same.
export function names(folders: string[]) {
  const short = (p: string) => p.split(/[\\/]/).filter(Boolean).slice(-2).join(' / ')
  const n = new Map<string, number>()
  for (const f of folders) n.set(short(f), (n.get(short(f)) ?? 0) + 1)
  return (f: string) => ((n.get(short(f)) ?? 0) > 1 ? f : short(f))
}

// How far the match is from the file, in words.
export function apartBy(off: number) {
  const s = Math.round(Math.abs(off) / 1000), m = Math.round(s / 60)
  return `${s < 90 ? `${s} seconds` : `about ${m} minutes`} ${off > 0 ? 'longer' : 'shorter'}`
}
