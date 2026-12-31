<script lang="ts">
  import { get, many, type Album, type Artist, type Group, type Song } from '../api'
  import { over, player, router } from '../state.svelte'
  import Card from '../parts/Card.svelte'
  import Cover from '../parts/Cover.svelte'
  import Face from '../parts/Face.svelte'
  import Icon from '../parts/Icon.svelte'
  import Songs from '../parts/Songs.svelte'
  import Tabs from '../parts/Tabs.svelte'
  type Found = { songs: Song[]; albums: Album[]; artists: Artist[]; instead: string }
  let q = $state(new URLSearchParams(location.search).get('q') ?? ''), found = $state.raw<Found | null>(null), error = $state(''), tab = $state<'All' | 'Songs' | 'Albums' | 'Artists'>('All')
  let genres = $state.raw<Group[]>([])
  get<Group[]>('/genres').then((l) => (genres = l.slice(0, 24))).catch(() => {})
  let n = 0
  $effect(() => {
    const text = q.trim(), me = ++n
    over.edited // names may have changed
    const t = setTimeout(async () => {
      router.go('/search' + (text ? '?q=' + encodeURIComponent(text) : ''), true)
      if (!text) { found = null; return }
      try { const r = await get<Found>('/search?limit=60&q=' + encodeURIComponent(text)); if (me === n) { found = r; error = '' } } catch (e) { if (me === n) error = (e as Error).message }
    }, 160)
    return () => clearTimeout(t)
  })
  const focus = (el: HTMLElement) => { if (matchMedia('(hover: hover)').matches) el.focus() }
  const from = $derived({ title: `Search: ${q.trim()}`, href: '/search?q=' + encodeURIComponent(q.trim()), kind: 'search' })
  const hues = [283, 200, 131, 328, 224, 26, 172, 350]
</script>

<h1 class="hid">Search</h1>
<label class="find beside"><Icon name="search" size={28} /><span class="hid">Search your music</span><input type="search" placeholder="Songs, albums, artists" autocomplete="off" spellcheck="false" bind:value={q} use:focus>{#if q}<button type="button" class="i" style="width:44px;height:44px" aria-label="Clear" onclick={() => (q = '')}><Icon name="x" /></button>{/if}</label>
{#if error}<p class="empty" role="alert">{error}</p>
{:else if found && q.trim()}
  <Tabs label="Show" tabs={[['All', 'All'], ['Songs', 'Songs'], ['Albums', 'Albums'], ['Artists', 'Artists']]} bind:value={tab} />
  {#if found.instead}<p class="soft">Showing results for <b style="color:#fff">{found.instead}</b></p>{/if}
  {#if !found.songs.length && !found.albums.length && !found.artists.length}<div class="empty"><h2>Nothing found for “{q.trim()}”</h2><p>Try fewer words, or ask for the song.</p><a class="p" href="/add"><Icon name="link" size={22} />Add music</a></div>{/if}
  {#if found.artists.length && (tab === 'All' || tab === 'Artists')}<section class="sec"><h2>Artists</h2><div class="g s">{#each found.artists.slice(0, tab === 'All' ? 7 : 20) as a (a.id)}<Card href="/artist/{a.id}" title={a.name} sub={many(a.songs, 'song')}>{#snippet art()}<Face of={a} size="100%" />{/snippet}</Card>{/each}</div></section>{/if}
  {#if found.songs.length && (tab === 'All' || tab === 'Songs')}<section class="sec"><h2>Songs</h2><Songs songs={tab === 'All' ? found.songs.slice(0, 8) : found.songs} {from} album /></section>{/if}
  {#if found.albums.length && (tab === 'All' || tab === 'Albums')}<section class="sec"><h2>Albums</h2><div class="g" class:s={tab === 'All'}>{#each found.albums.slice(0, tab === 'All' ? 7 : 20) as a (a.id)}<Card href="/album/{a.id}" title={a.name} sub={a.artist}>{#snippet art()}<Cover id={a.id} size="100%" r={8} />{/snippet}</Card>{/each}</div></section>{/if}
{:else if genres.length}
  <section class="sec"><h2>Browse by genre</h2><div class="tiles">{#each genres as x, i}<a href="/library?tab=Songs&genre={encodeURIComponent(x.name)}" style="background:hsl({hues[i % 8]} 36% 24%)"><b class="cut">{x.name}</b><span class="small">{many(x.songs, 'song')}</span></a>{/each}</div></section>
{:else if !player.song}<p class="empty">Type a name. Small spelling mistakes are fine.</p>{/if}

<style>
  .find { display: flex; align-items: center; gap: 16px; min-height: 72px; border-radius: 20px; background: #1d1d1d; border: 1px solid rgba(255,255,255,.2); padding: 0 12px 0 22px }
  .find:focus-within { border-color: #fff }
  input { flex: 1; min-width: 0; height: 70px; border: 0; background: none; color: #fff; font: 500 20px Roboto, system-ui, sans-serif; outline: 0 }
  input::-webkit-search-cancel-button { display: none }
  .tiles { display: grid; grid-template-columns: repeat(auto-fill, minmax(170px, 1fr)); gap: 14px }
  .tiles a { display: flex; flex-direction: column; justify-content: space-between; height: 104px; border-radius: 14px; padding: 16px; text-decoration: none; min-width: 0 }
  .tiles a:hover { filter: brightness(1.2) }
  .tiles b { font-size: 18px; line-height: 24px }
  @media (max-width: 760px) { .tiles { grid-template-columns: repeat(2, minmax(0, 1fr)) } }
</style>
