<script lang="ts">
  // One folder of the music library, as it is on disk.
  import { long, many, type Song } from '../api'
  import { folderHref, gather, listMenu, me, over, player, router, trying } from '../state.svelte'
  import Icon from './Icon.svelte'
  import Load from './Load.svelte'
  import Songs from './Songs.svelte'
  let { path }: { path: string } = $props()
  type Dir = { folders: { name: string; path: string; songs: number }[]; songs: Song[]; about: { trail: { name: string; path: string }[]; songs: number; ms: number } }
  const all = async (f: (l: Song[]) => void) => { const l = await trying(() => gather('folder', path)); if (l) f(l) }
</script>

<Load path="/browse?path={encodeURIComponent(path)}">{#snippet show(d: Dir)}
  {@const trail = d.about.trail}{@const name = trail[trail.length - 1].name}{@const from = { title: name, href: router.path, kind: 'folder' }}
  <header class="sec" style="gap:8px">
    <nav aria-label="Where you are" class="crumbs roomy"><a href="/library?tab=Folders">Folders</a>{#each trail as t, i (t.path)}<Icon name="fwd" size={16} />{#if i === trail.length - 1}<span class="cut" aria-current="page">{t.name}</span>{:else}<a class="cut" href={folderHref(t.path)}>{t.name}</a>{/if}{/each}</nav>
    <div class="top"><div style="min-width:0"><h1>{name}</h1><p style="color:#d0d0d0">{d.folders.length ? many(d.folders.length, 'folder') + ', ' : ''}{many(d.about.songs, 'song')}{d.about.ms ? ', ' + long(d.about.ms) : ''}</p></div>
      {#if d.about.songs}<div class="row" style="gap:10px"><button type="button" class="p solid" onclick={() => all((l) => player.start(l, 0, from, false))}><Icon name="play" size={22} />Play all</button><button type="button" class="p" onclick={() => all((l) => player.shuffled(l, from))}><Icon name="shuffle" size={22} />Shuffle</button>{#if !me.guest}<button type="button" class="p hide" onclick={() => all((l) => (over.adding = l.map((s) => s.id)))}><Icon name="save" size={22} />Add all to a playlist</button>{/if}<button type="button" class="i" style="width:48px;height:48px" aria-label="More for this folder" aria-haspopup="menu" onclick={(e) => over.open(e, listMenu(() => gather('folder', path), me.owner ? [{ icon: 'search', label: 'Update details', line: true, run: async () => { const songs = await trying(() => gather('folder', path)); if (songs?.length) over.update = { songs, name: path.split(/[\\/]/).filter(Boolean).at(-1) ?? 'Folder' } } }] : []))}><Icon name="more" /></button></div>{/if}</div>
  </header>
  {#if d.folders.length}<ul class="dirs">{#each d.folders as f (f.path)}<li><a class="r" href={folderHref(f.path)}><Icon name="folder" size={28} /><span class="names"><span class="cut t1">{f.name}</span><span class="small soft">{many(f.songs, 'song')}</span></span></a></li>{/each}</ul>{/if}
  {#if d.songs.length}<section class="sec">{#if d.folders.length}<h2>Songs</h2>{/if}<Songs songs={d.songs} {from} album /></section>{/if}
  {#if !d.folders.length && !d.songs.length}<p class="empty">There is no music in this folder.</p>{/if}
{/snippet}</Load>

<style>
  .crumbs { display: flex; align-items: center; gap: 6px; flex-wrap: wrap; font-size: 15px; color: #d0d0d0 }
  .crumbs a { text-decoration: none; min-height: 44px; display: flex; align-items: center }
  .crumbs a:hover { text-decoration: underline }
  .crumbs span { color: #fff; font-weight: 500 }
  .top { display: flex; align-items: center; justify-content: space-between; gap: 20px; flex-wrap: wrap }
  h1 { overflow-wrap: anywhere }
  .dirs { list-style: none; margin: 0; padding: 0; display: grid; grid-template-columns: repeat(auto-fill, minmax(min(280px, 100%), 1fr)); gap: 12px }
  .dirs .r { background: rgba(255,255,255,.07); padding: 12px 18px; min-height: 68px }
  .dirs .r:hover { background: rgba(255,255,255,.13) }
  .names { display: flex; flex-direction: column; min-width: 0 }
  .t1 { font-size: 15px; line-height: 21px; font-weight: 500 }
</style>
