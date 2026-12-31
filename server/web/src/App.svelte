<script lang="ts">
  import { get, many, onSignedOut, post, type User } from './api'
  import { asks, me, notes, over, player, router } from './state.svelte'
  import { moved } from './moved'
  import Account from './parts/Account.svelte'
  import Bar from './parts/Bar.svelte'
  import Icon from './parts/Icon.svelte'
  import Logo from './parts/Logo.svelte'
  import Mosaic from './parts/Mosaic.svelte'
  import Overlays from './parts/Overlays.svelte'
  import Welcome from './pages/Welcome.svelte'
  import Setup from './pages/Setup.svelte'
  import Home from './pages/Home.svelte'
  import Search from './pages/Search.svelte'
  import Library from './pages/Library.svelte'
  import Album from './pages/Album.svelte'
  import Artist from './pages/Artist.svelte'
  import Playlist from './pages/Playlist.svelte'
  import ForYou from './pages/ForYou.svelte'
  import Mix from './pages/Mix.svelte'
  import Stats from './pages/Stats.svelte'
  import Requests from './pages/Requests.svelte'
  import Add from './pages/Add.svelte'
  import Settings from './pages/Settings.svelte'
  import ServerPage from './pages/Server.svelte'
  import Playing from './pages/Playing.svelte'
  import Sing from './pages/Sing.svelte'

  type Hello = { setup: boolean; code: boolean; user: User | null; first?: boolean }
  let hello = $state<Hello | null>(null), error = $state('')
  let first = $state(false) // a new server's second step is still to be answered
  const enter = (u: User) => { me.user = u; me.refresh(); player.restore() }
  async function start() {
    error = ''
    try { const h = await get<Hello>('/hello'); if (h.user) enter(h.user); first = !!h.first; hello = h } catch (e) { error = (e as Error).message }
  }
  onSignedOut(() => { if (me.user) { player.clear(); me.user = null; me.playlists = []; asks.waiting = 0; first = false; hello = { setup: false, code: false, user: null } } })
  start()

  const at = $derived(router.parts[0] ?? '')
  const id = $derived(router.parts[1] ?? '')
  const pages = { '': Home, search: Search, library: Library, foryou: ForYou, stats: Stats, requests: Requests, add: Add, settings: Settings, server: ServerPage } as const
  const Page = $derived(pages[at as keyof typeof pages])
  const names: Record<string, string> = { '': 'Home', search: 'Search', library: 'Library', foryou: 'Made for you', stats: 'Your listening', requests: 'Requests', add: 'Add music', settings: 'Settings', server: 'This server' }
  function keys(e: KeyboardEvent) {
    if (!me.user || first) return
    const typing = (e.target as Element).closest?.('input:not([type=range]):not([type=checkbox]),textarea,select')
    if ((e.ctrlKey || e.metaKey) && !e.altKey && !e.shiftKey && e.key.toLowerCase() === 'k') { e.preventDefault(); if (over.quick) over.quick = false; else if (!over.busy) over.quick = true }
    if (typing || over.busy || e.ctrlKey || e.metaKey || e.altKey) return
    if (e.key === '/') { e.preventDefault(); over.quick = true }
    if (e.key.toLowerCase() === 'l' && player.song && at !== 'sing') { e.preventDefault(); if (at === 'playing') router.back(); else router.go('/playing?lyrics') }
  }
  // Messages about one's own requests: each is given once.
  type News = { id: string; name: string; kind: 'approved' | 'declined' | 'ready' | 'grew' | 'tracked' | 'untracked'; reason: string; playlist: string }
  async function hear() {
    if (document.hidden) return
    asks.refresh()
    const l = await post<News[]>('/requests/news').catch(() => [])
    const show = (n: News) => ({ label: 'Open', run: () => router.go('/requests?open=' + n.id) })
    if (l.length > 2) notes.say(`${many(l.length, 'request has', 'requests have')} news`, { label: 'Open', run: () => router.go('/requests?whose=mine') })
    else for (const n of l) notes.say(n.kind === 'ready' ? `“${n.name}” is ready` : n.kind === 'grew' ? `New songs of “${n.name}” are ready` : n.kind === 'tracked' ? `“${n.name}” is tracked now` : n.kind === 'untracked' ? `The owner does not want to track “${n.name}”` : n.kind === 'approved' ? `“${n.name}” was approved` : `“${n.name}” was not approved${n.reason ? `: ${n.reason}` : ''}`, show(n))
    if (l.length) me.refresh()
  }
  $effect(() => { const to = moved(router.path); if (to) router.go(to, true) })
  const listens = $derived(!!me.user && !me.guest && !first)
  $effect(() => { if (!listens) return; hear(); const t = setInterval(hear, 60000); return () => clearInterval(t) })
  $effect(() => { const s = player.song; document.title = s && (player.playing || at === 'playing' || at === 'sing') ? `${s.title} · ${s.artist}` : `${names[at] ? names[at] + ' · ' : ''}Grooly` })
</script>

<svelte:window onkeydown={keys} />
{#if error}
  <div class="app"><div class="empty" style="margin:auto"><Logo size={64} /><p role="alert">{error}</p><button type="button" class="p solid" onclick={start}>Try again</button></div></div>
{:else if hello && !me.user}
  <Welcome setup={hello.setup} code={hello.code} enter={(u) => { first = !!hello?.setup; enter(u) }} />
{:else if me.user && first}
  <Setup done={() => { first = false; router.go('/', true) }} />
{:else if me.user}
  {#if at === 'playing'}<Playing />{:else if at === 'sing'}<Sing />{:else}
    <div class="app">
      <nav aria-label="Main" class="rail">
        <a href="/" aria-label="Grooly" class="logo"><Logo /></a>
        {#each [['', 'home', 'Home'], ['search', 'search', 'Search'], ['library', 'lib', 'Library']] as const as [k, icon, label]}
          <a href="/{k}" class="n" aria-current={at === k ? 'page' : undefined}><Icon name={icon} size={26} /><span>{label}</span></a>
        {/each}
        {#if !me.guest}<a href="/requests" class="n" aria-current={at === 'requests' || at === 'add' ? 'page' : undefined}><Icon name="into" size={26} /><span>Requests</span>{#if asks.waiting}<span class="badge">{asks.waiting > 99 ? '99+' : asks.waiting}<span class="hid"> waiting for you</span></span>{/if}</a>{/if}
        {#if me.playlists.length}<div class="pins">{#each me.playlists.slice(0, 4) as p (p.id)}<a href="/playlist/{p.id}" class="t" aria-label="Playlist: {p.name}" title={p.name}><Mosaic covers={p.covers} /></a>{/each}</div>{/if}
      </nav>
      <main class="main">
        <Account />
        {#if Page}<Page />{:else if at === 'album'}{#key id}<Album {id} />{/key}{:else if at === 'artist'}{#key id}<Artist {id} />{/key}{:else if at === 'playlist'}{#key id}<Playlist {id} />{/key}{:else if at === 'mix'}{#key id}<Mix key={id} />{/key}
        {:else}<div class="empty"><h1>Nothing here</h1><p>This page does not exist.</p><a class="p" href="/">Go home</a></div>{/if}
        <Bar />
      </main>
    </div>
  {/if}
{/if}
{#if me.user}<Overlays />{/if}
