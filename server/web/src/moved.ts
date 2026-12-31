// Pages that have moved. Old addresses, bookmarks and links in messages still lead to the right place.
export function moved(path: string): string {
  const [at, more = ''] = path.split('?'), q = new URLSearchParams(more), open = q.get('open')
  if (at === '/history') return '/library?tab=History'
  if (at === '/server' && q.get('tab') === 'Requests') return q.get('view') === 'settings' ? '/server?tab=Downloads' : open ? '/requests?open=' + open : '/requests'
  if (at === '/add' && q.get('tab') === 'mine') return open ? '/requests?open=' + open : '/requests?whose=mine'
  return ''
}
