<script lang="ts">
  // Search that opens over any page with / or Ctrl+K.
  import { get, many, type Album, type Artist, type Playlist, type Song } from '../api'
  import type { IconName } from '../icons'
  import { folderHref, gather, me, over, player, router, trying, type Kind } from '../state.svelte'
  import Cover from './Cover.svelte'
  import Face from './Face.svelte'
  import Icon from './Icon.svelte'
  import Mosaic from './Mosaic.svelte'

  type Place = { name: string; path: string; songs: number; in: string }
  type Found = { songs: Song[]; albums: Album[]; artists: Artist[]; folders: Place[]; instead: string }
  type Hit = { key: string; title: string; sub: string; kind: string; href?: string; song?: Song; album?: string; artist?: Artist; covers?: string[]; icon?: IconName; all?: [Kind, string] }
  let q = $state(''), found = $state.raw<Found | null>(null), error = $state(''), at = $state(0), said = $state(''), list = $state<HTMLElement>()
  const text = $derived(q.trim())

  const pages = $derived(([['foryou', 'star', 'Made for you', 'Mixes and lists from what you play'], ['stats', 'clock', 'Your listening', 'Time, top artists, albums and songs'], ['history', 'clock', 'History', 'What you played'], ['library?tab=Favourites', 'heart', 'Favourites', 'Songs you like'], ['add', 'link', 'Add music', 'From a link or a list'], ['library?tab=Folders', 'folder', 'Folders', 'Your music as it is on disk'], ['settings', 'gear', 'Settings', 'Playback, devices and your account'], ...(me.owner ? [['server', 'server', 'This server', 'People, requests and music folders']] : [])] as [string, IconName | 'star', string, string][]).filter(([p]) => !me.guest || !['stats', 'history', 'library?tab=Favourites', 'add'].includes(p)))
  const has = (name: string) => { const w = name.toLowerCase().split(/[^\p{L}\p{N}\p{M}]+/u); return text.toLowerCase().split(/\s+/).every((x) => w.some((y) => y.startsWith(x))) }
  const pageHits = (l: typeof pages): Hit[] => l.map(([p, i, title, sub]) => ({ key: p, title, sub, kind: 'Page', href: '/' + p, icon: i === 'star' ? 'save' : i }))
  const listHits = (l: Playlist[]): Hit[] => l.map((p) => ({ key: 'p' + p.id, title: p.name, sub: many(p.songs, 'song'), kind: 'Playlist', href: '/playlist/' + p.id, covers: p.covers, all: ['playlist', p.id] }))
  const groups = $derived.by((): [string, Hit[]][] => {
    if (!text) return ([['Your playlists', listHits(me.playlists.slice(0, 4))], ['Go to', pageHits(pages)]] as [string, Hit[]][]).filter(([, l]) => l.length)
    const f = found
    return ([
      ['Songs', (f?.songs ?? []).slice(0, 5).map((s) => ({ key: 's' + s.id, title: s.title, sub: s.artist + ' · ' + s.album, kind: 'Song', song: s, album: s.albumId }))],
      ['Artists and albums', [...(f?.artists ?? []).slice(0, 3).map((a) => ({ key: 'a' + a.id, title: a.name, sub: many(a.songs, 'song'), kind: 'Artist', href: '/artist/' + a.id, artist: a, all: ['artist', a.id] as [Kind, string] })), ...(f?.albums ?? []).slice(0, 3).map((a) => ({ key: 'l' + a.id, title: a.name, sub: [a.artist, a.year || ''].filter(Boolean).join(', '), kind: 'Album', href: '/album/' + a.id, album: a.id, all: ['album', a.id] as [Kind, string] }))]],
      ['Playlists and folders', [...listHits(me.playlists.filter((p) => has(p.name)).slice(0, 3)), ...(f?.folders ?? []).slice(0, 3).map((d) => ({ key: 'd' + d.path, title: d.name, sub: [d.in, many(d.songs, 'song')].filter(Boolean).join(' · '), kind: 'Folder', href: folderHref(d.path), icon: 'folder' as const, all: ['folder', d.path] as [Kind, string] }))]],
      ['Go to', pageHits(pages.filter(([, , t]) => has(t)).slice(0, 2))],
    ] as [string, Hit[]][]).filter(([, l]) => l.length)
  })
  const hits = $derived(groups.flatMap(([, l]) => l))
  const number = $derived(new Map(hits.map((h, i) => [h.key, i])))

  let n = 0
  $effect(() => {
    const look = text, mine = ++n
    if (!look) { found = null; error = ''; at = 0; return }
    const t = setTimeout(async () => {
      try { const r = await get<Found>('/search?folders=1&limit=30&q=' + encodeURIComponent(look)); if (mine === n) { found = r; error = ''; at = 0 } } catch (e) { if (mine === n) error = (e as Error).message }
    }, 110)
    return () => clearTimeout(t)
  })

  const shown = (el: HTMLDialogElement) => { el.showModal() }
  const close = () => (over.quick = false)
  async function use(h: Hit, next = false) {
    if (next) {
      const l = h.song ? [h.song] : h.all ? await trying(() => gather(...h.all!)) : null
      if (l?.length) { player.add(l, true); said = `Plays next: ${h.title}`; setTimeout(() => (said = ''), 4000) }
      return
    }
    close()
    if (h.song) player.start(found!.songs, found!.songs.indexOf(h.song), { title: 'Search: ' + text, href: '/search?q=' + encodeURIComponent(text), kind: 'search' }, false)
    else if (h.href) router.go(h.href)
  }
  function keys(e: KeyboardEvent) {
    if (e.isComposing) return
    if (e.key === 'ArrowDown') at = (at + 1) % Math.max(1, hits.length)
    else if (e.key === 'ArrowUp') at = (at - 1 + hits.length) % Math.max(1, hits.length)
    else if (e.key === 'Enter') { if (hits[at]) use(hits[at], e.shiftKey) }
    else return
    e.preventDefault()
    requestAnimationFrame(() => list?.querySelector(`[data-i="${at}"]`)?.scrollIntoView({ block: 'nearest' }))
  }
  // The typed letters are underlined where they were found.
  function marks(t: string): [string, boolean][] {
    const ws = text.split(/\s+/).filter(Boolean).map((w) => w.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'))
    if (!ws.length) return [[t, false]]
    return t.split(new RegExp(`(?<![\\p{L}\\p{N}])(${ws.join('|')})`, 'giu')).map((x, i) => [x, i % 2 === 1])
  }
</script>

{#snippet marked(t: string)}{#each marks(t) as [x, on]}{#if on}<u>{x}</u>{:else}{x}{/if}{/each}{/snippet}

<dialog use:shown onclose={close} onclick={(e) => { if (e.target === e.currentTarget) close() }} aria-label="Search everything">
  <div class="top"><Icon name="search" size={26} />
    <!-- svelte-ignore a11y_autofocus -->
    <input bind:value={q} onkeydown={keys} autofocus placeholder="Songs, artists, albums, folders" aria-label="Search everything" role="combobox" aria-expanded="true" aria-controls="quick" aria-activedescendant={hits[at] ? 'quick' + at : undefined} autocomplete="off" spellcheck="false" enterkeyhint="go">
    <span class="hide"><kbd>Esc</kbd></span><button type="button" class="i" style="width:44px;height:44px" aria-label="Close" onclick={close}><Icon name="x" size={22} /></button></div>
  <div class="hits" id="quick" role="listbox" aria-label="Found" tabindex="-1" bind:this={list}>
    {#if error}<p class="msg" role="alert">{error}</p>
    {:else if text && found && !hits.length}<p class="msg">Nothing found for “{text}”. {#if !me.guest}<a href="/add" onclick={close}>Add music</a>{/if}</p>{/if}
    {#if text && found?.instead && hits.length}<p class="msg small">Showing results for <b>{found.instead}</b></p>{/if}
    {#each groups as [name, l] (name)}<div role="group" aria-label={name}><h2>{name}</h2>
      {#each l as h (h.key)}{@const i = number.get(h.key)!}
        <!-- svelte-ignore a11y_click_events_have_key_events -->
        <div class="hit" class:at={i === at} id="quick{i}" data-i={i} role="option" tabindex="-1" aria-selected={i === at} onclick={(e) => use(h, e.shiftKey)} onpointermove={() => (at = i)}>
          {#if h.covers}<Mosaic covers={h.covers} />{:else if h.icon}<span class="ic"><Icon name={h.icon} /></span>{:else if h.artist}<Face of={h.artist} />{:else}<Cover id={h.album!} />{/if}
          <span class="names"><span class="cut t1">{@render marked(h.title)}</span><span class="cut small soft">{@render marked(h.sub)}</span></span>
          {#if i === at}<span class="small hide go">{h.song ? 'Play' : 'Open'} <kbd>Enter</kbd></span>{/if}<span class="small soft kind" class:away={i === at}>{h.kind}</span>
        </div>{/each}</div>{/each}
  </div>
  <div class="tips small soft hide" role="status">{#if said}<span style="color:#fff"><Icon name="check" size={18} />{said}</span>{:else}<span><kbd>↑</kbd><kbd>↓</kbd>Choose</span><span><kbd>Enter</kbd>Play or open</span><span><kbd>Shift + Enter</kbd>Play next</span>{/if}</div>
</dialog>

<style>
  dialog { box-sizing: border-box; border: 1px solid rgba(255,255,255,.12); border-radius: 22px; background: #1d1d1d; color: #fff; padding: 0; width: min(680px, calc(100vw - 32px)); max-width: none; --top: clamp(16px, 10vh, 96px); max-height: calc(100dvh - var(--top) - 16px); margin: var(--top) auto auto; font-family: Roboto, system-ui, sans-serif; box-shadow: 0 40px 120px rgba(0,0,0,.7); overflow: hidden }
  dialog[open] { display: flex; flex-direction: column }
  dialog::backdrop { background: rgba(0,0,0,.68); backdrop-filter: blur(3px) }
  dialog :global(*) { box-sizing: border-box }
  .top { display: flex; align-items: center; gap: 14px; padding: 8px 14px 8px 22px; border-bottom: 1px solid rgba(255,255,255,.12); flex: none }
  input { flex: 1; min-width: 0; height: 60px; border: 0; background: none; color: #fff; font: 500 22px Roboto, system-ui, sans-serif; outline: 0 }
  .hits { overflow: auto; padding: 4px 10px 12px; min-height: 0; outline: 0; overscroll-behavior: contain }
  h2 { margin: 14px 12px 4px; font-size: 14px; line-height: 20px; font-weight: 500; color: #b3b3b3 }
  .hit { display: flex; align-items: center; gap: 14px; min-height: 64px; padding: 8px 12px; border-radius: 12px; cursor: pointer }
  .at { background: rgba(255,255,255,.12) }
  .names { display: flex; flex-direction: column; flex: 1; min-width: 0 }
  .t1 { font-size: 16px; line-height: 22px; font-weight: 500 }
  u { text-underline-offset: 4px; text-decoration-thickness: 2px }
  .ic { width: 48px; height: 48px; border-radius: 12px; background: rgba(255,255,255,.1); display: flex; align-items: center; justify-content: center; flex: none }
  .go { display: flex; align-items: center; gap: 8px; color: #e4e4e4 }
  .kind { flex: none }
  .away { display: none }
  .msg { margin: 0; padding: 18px 12px 6px; color: #d0d0d0; line-height: 24px }
  .msg b, .msg a { color: #fff }
  .tips { display: flex; min-height: 56px; gap: 22px; align-items: center; padding: 14px 22px; border-top: 1px solid rgba(255,255,255,.12); flex: none }
  .tips span { display: flex; gap: 8px; align-items: center }
  kbd { font: 500 13px/18px Roboto, system-ui, sans-serif; background: rgba(255,255,255,.12); border-radius: 7px; padding: 4px 9px; color: #e4e4e4 }
  @media (max-width: 760px) { dialog { --top: 16px } input { font-size: 19px } .top { padding-left: 16px } .away { display: block } }
</style>
