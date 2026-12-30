// Keys for going through a long review: they work when a card itself is selected, never inside its fields.
export function keys(e: KeyboardEvent, on: { play: () => void; apply: () => void; skip: () => void; move?: (by: number) => void }) {
  const card = e.currentTarget as HTMLElement
  if (e.target !== card || e.ctrlKey || e.metaKey || e.altKey) return
  if (e.key === ' ') on.play()
  else if (e.key === 'Enter') on.apply()
  else if (e.key.toLowerCase() === 's') on.skip()
  else if ((e.key === 'ArrowDown' || e.key === 'ArrowUp') && on.move) on.move(e.key === 'ArrowDown' ? 1 : -1)
  else return
  e.preventDefault()
}
