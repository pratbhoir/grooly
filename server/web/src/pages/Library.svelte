<script lang="ts">
  import { many, post, type Album, type Artist, type Song } from '../api'
  import { folderHref, likes, me, over, router } from '../state.svelte'
  import Card from '../parts/Card.svelte'
  import Cover from '../parts/Cover.svelte'
  import Face from '../parts/Face.svelte'
  import Folder from '../parts/Folder.svelte'
  import History from '../parts/History.svelte'
  import Icon from '../parts/Icon.svelte'
  import Load from '../parts/Load.svelte'
  import LookNow from '../parts/LookNow.svelte'
  import More from '../parts/More.svelte'
  import Mosaic from '../parts/Mosaic.svelte'
  import Songs from '../parts/Songs.svelte'
  import Tabs from '../parts/Tabs.svelte'
  const q = $derived(new URLSearchParams(router.path.split('?')[1] ?? ''))
  type T = 'Playlists' | 'Albums' | 'Artists' | 'Songs' | 'Folders' | 'History'
  const tabs = $derived(([['Playlists', 'Playlists'], ['Albums', 'Albums'], ['Artists', 'Artists'], ['Songs', 'Songs'], ['Folders', 'Folders'], ['History', 'History']] as [T, string][]).filter(([k]) => !me.guest || (k !== 'Playlists' && k !== 'History')))
  const loved = $derived(q.get('tab') === 'Favourites') // an address from before
  const tab = $derived(loved ? 'Songs' : (q.get('tab') as T) ?? (me.guest || !me.playlists.length ? 'Albums' : 'Playlists'))
  const by = $derived(loved ? 'liked' : q.get('by') ?? ''), genre = $derived(q.get('genre') ?? ''), path = $derived(q.get('path') ?? '')
  const to = (o: Record<string, string>) => router.go('/library?' + new URLSearchParams({ tab, ...o }), true)
  let read = $state(0) // counts up when a look for new music has ended
  type Dir = { folders: { name: string; path: string; songs: number }[] }
  const orders = $derived(tab === 'Albums' ? [['', 'Name'], ['new', 'Newest here'], ['year', 'Year']] : tab === 'Artists' ? [['', 'Name'], ['plays', 'Most played'], ['songs', 'Most songs']] : [['', 'Name'], ['new', 'Newest here'], ['plays', 'Most played']])
  const make = () => (over.ask = { title: 'New playlist', field: 'Name', button: 'Make', run: async (v) => { const r = await post<{ id: string }>('/playlists', { name: v }); await me.refresh(); router.go('/playlist/' + r.id) } })
</script>

{#if tab === 'Folders' && path}{#key path}<Folder {path} />{/key}{:else}
<header class="head" style="flex-wrap:wrap"><h1>Library</h1><div class="row" style="gap:10px">{#if !me.guest}<button type="button" class="p" onclick={make}><Icon name="plus" size={22} />New playlist</button>{/if}</div></header>
<div class="head" style="flex-wrap:wrap"><Tabs label="Show" {tabs} value={tab} pick={(k) => router.go('/library?tab=' + k, true)} />
  <div class="row" style="gap:12px">{#if !me.guest && ['Albums', 'Artists', 'Songs'].includes(tab)}<button type="button" class="f fav" aria-pressed={by === 'liked'} onclick={() => to(by === 'liked' ? {} : { by: 'liked' })}><Icon name="heart" size={18} />Favourites</button>{/if}
  {#if ['Albums', 'Artists', 'Songs'].includes(tab) && by !== 'liked'}<label class="order"><Icon name="sort" size={20} /><span class="hid">Order</span><select value={by} onchange={(e) => to({ by: e.currentTarget.value, ...(genre ? { genre } : {}) })}>{#each orders as [k, t]}<option value={k}>{t}</option>{/each}</select></label>{/if}</div></div>

{#if tab === 'Playlists'}
  <div class="g">{#each me.playlists as p (p.id)}<Card href="/playlist/{p.id}" title={p.name} sub={many(p.songs, 'song')}>{#snippet art()}<Mosaic covers={p.covers} size="100%" />{/snippet}</Card>{/each}</div>
  {#if !me.playlists.length}<div class="empty"><h2>No playlists yet</h2><p>Make one here, or bring one in from a link or a list.</p></div>{/if}
{:else if tab === 'Albums'}
  <More path="/albums?by={by}" empty={by === 'liked' ? 'Press the heart on an album to keep it here.' : 'No albums yet.'}>{#snippet show(l: Album[])}<div class="g">{#each l as a (a.id)}<Card href="/album/{a.id}" title={a.name} sub={by === 'year' && a.year ? `${a.year} · ${a.artist}` : a.artist}>{#snippet art()}<Cover id={a.id} size="100%" r={8} />{/snippet}</Card>{/each}</div>{/snippet}</More>
{:else if tab === 'Artists'}
  <More path="/artists?by={by}" empty={by === 'liked' ? 'Press the heart on an artist’s page to keep them here.' : 'No artists yet.'}>{#snippet show(l: Artist[])}<div class="g faces">{#each l as a (a.id)}<a class="c" href="/artist/{a.id}"><Face of={a} size="100%" /><span class="who"><span class="cut" title={a.name}>{a.name}</span>{#if likes.is(a)}<Icon name="heartf" size={16} /><span class="hid">, a favourite</span>{/if}</span><span class="small soft">{many(a.songs, 'song')}</span></a>{/each}</div>{/snippet}</More>
{:else if tab === 'Songs'}
  {#if genre}<div class="row"><h2>{genre}</h2><button type="button" class="f" onclick={() => router.go('/library?tab=Songs', true)}>All songs</button></div>{/if}
  <More path="/songs?by={by}&genre={encodeURIComponent(genre)}" step={100} empty={by === 'liked' ? 'Press the heart on a song to keep it here.' : by === 'plays' ? 'Songs you play appear here.' : 'No songs yet.'}>{#snippet show(l: Song[])}<Songs songs={l} from={{ title: by === 'liked' ? 'Favourites' : genre || 'All songs', href: router.path, kind: 'list' }} album plays={by === 'plays'} />{/snippet}</More>
{:else if tab === 'History' && !me.guest}<History />
{:else}
  {#if me.owner}<LookNow done={() => read++} />{/if}
  <Load path="/browse" again={read}>{#snippet show(d: Dir)}
    <ul class="dirs">{#each d.folders as f (f.path)}<li><a class="r" href={folderHref(f.path)}><Icon name="folder" size={28} /><span style="min-width:0"><span class="cut" style="display:block;font-size:15px;line-height:21px;font-weight:500">{f.name}</span><span class="small soft">{many(f.songs, 'song')}</span></span></a></li>{/each}</ul>
    {#if !d.folders.length}<p class="empty">There are no music folders yet.</p>{/if}
    {#if me.owner}<div><a class="p" href="/server?tab=Folders"><Icon name="gear" size={20} />Manage music folders</a></div>{/if}
  {/snippet}</Load>
{/if}
{/if}

<style>
  .order { display: flex; align-items: center; gap: 8px; color: #d0d0d0 }
  select { height: 44px; border: 0; background: #000; color: #fff; font: 500 14px Roboto, system-ui, sans-serif; border-radius: 10px; padding: 0 8px; cursor: pointer }
  .fav { display: inline-flex; align-items: center; gap: 8px }
  .faces { row-gap: 34px }
  .faces .c { align-items: center; text-align: center; border-radius: 14px }
  .faces .c:hover { opacity: .82 }
  .who { display: flex; align-items: center; justify-content: center; gap: 7px; max-width: 100%; margin-top: 14px; font-size: 16px; line-height: 22px; font-weight: 500 }
  .dirs { list-style: none; margin: 0; padding: 0; display: grid; grid-template-columns: repeat(auto-fill, minmax(min(280px, 100%), 1fr)); gap: 12px }
  .dirs .r { background: rgba(255,255,255,.07); padding: 12px 18px; min-height: 68px }
  .dirs .r:hover { background: rgba(255,255,255,.13) }
</style>
