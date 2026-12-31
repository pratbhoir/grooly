// What a play was started from, for “Recently played”. Searches, folders and other lists are not kept by name:
// they go by the song that was started, so that a long list does not fill the row.
export type Source = { kind: string; id: string }
export function sourceOf(from: { href: string } | null | undefined, first: string): Source {
  const [path, q = ''] = (from?.href ?? '').split('?'), [, page, id = ''] = path.split('/')
  if (id && ['album', 'artist', 'playlist'].includes(page)) return { kind: page, id }
  if (id && page === 'mix') try { return { kind: 'mix', id: decodeURIComponent(id) } } catch { /* not a mix then */ }
  if (page === 'library' && new URLSearchParams(q).get('by') === 'liked') return { kind: 'liked', id: '' }
  return { kind: 'song', id: first }
}
