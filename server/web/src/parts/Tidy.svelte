<script lang="ts" module>
  export type Look = { running: boolean; checked: boolean; done: number; all: number; found: number; filled?: number; album: string; at: number; problem: string }
</script>

<script lang="ts">
  // Covers, albums and artists that need the owner's eye.
  import { del, get, many, post, put, type Album, type Artist } from '../api'
  import { changed, over, router, trying } from '../state.svelte'
  import Cover from './Cover.svelte'
  import Face from './Face.svelte'
  import Found from './Found.svelte'
  import Switch from './Switch.svelte'
  let { on, look, facesOn, faces, reload }: { on: boolean; look: Look; facesOn: boolean; faces: Look; reload: () => Promise<void> } = $props()
  type Sub = 'songs' | 'covers' | 'albums' | 'artists'
  type X = Album | Artist
  type Join = { id: string; name: string; songs: number; to: string; into: string }
  type V<T> = { found: T[]; bare: T[]; same: T[][]; joins: Join[] }
  const sub = $derived((new URLSearchParams(router.path.split('?')[1] ?? '').get('of') ?? 'songs') as Sub)
  let v = $state.raw<V<Album> | null>(null), w = $state.raw<V<Artist> | null>(null), error = $state(''), busy = $state(false), all = $state(false)
  let keep = $state<Record<string, string>>({}), out = $state<Record<string, boolean>>({}) // the one that stays; those left out
  const load = () => sub === 'songs' ? Promise.resolve() : (sub === 'artists' ? get<V<Artist>>('/tidy/artists').then((x) => { w = x }) : get<V<Album>>('/tidy').then((x) => { v = x })).then(() => (error = '')).catch((e) => (error = e.message))
  $effect(() => { sub; look.found; look.running; faces.found; faces.running; over.joined; over.pictured; load() })
  const act = async (f: () => Promise<unknown>, done?: string) => { busy = true; await trying(f, done); await Promise.all([reload(), load()]); busy = false }
  const key = (g: X[]) => g.map((a) => a.id).join()
  const stays = (g: X[]) => keep[key(g)] ?? g[0].id
  const others = (g: X[]) => g.filter((a) => a.id !== stays(g) && !out[a.id]).map((a) => a.id)
  const join = (g: X[]) => act(async () => { await post(sub === 'artists' ? '/artistjoins' : '/joins', { to: stays(g), from: others(g) }); if (sub === 'albums') changed(stays(g)) }, 'Joined')
  const about = (a: X) => ('artist' in a ? [a.artist, a.year || '', many(a.songs, 'song')] : [many(a.songs, 'song')]).filter(Boolean).join(' · ')
  const go = (of: Sub) => { all = false; router.go('/server?tab=Tidy&of=' + of, true) }
</script>

{#snippet pic(a: X)}{#if 'artist' in a}<Cover id={a.id} size="100%" r={8} />{:else}<Face of={a} size="100%" />{/if}{/snippet}
{#snippet pics(l: X[])}<ul class="pics">{#each l as a (a.id)}<li><button type="button" class:mid={!('artist' in a)} onclick={() => ('artist' in a ? (over.art = a) : (over.face = a))} aria-label="Change the picture of {a.name}">{@render pic(a)}<span class="t cut">{a.name}</span><span class="small soft cut">{'artist' in a ? a.artist : many(a.songs, 'song')}</span></button></li>{/each}</ul>{/snippet}
{#snippet progress(l: Look, what: string, path: string, none: string)}<div class="set"><span style="flex:1;min-width:0" role="status"><b>{l.running ? (l.checked ? `Looking: ${l.done.toLocaleString('en')} of ${l.all.toLocaleString('en')}, ${l.found.toLocaleString('en')} found` : none) : l.problem ? 'Stopped early' : l.at ? (l.all ? `${l.found.toLocaleString('en')} of ${many(l.all, what)} found` : 'Nothing new to look for') : 'Not started yet'}</b><span class="small soft cut" style="display:block">{l.running ? l.album || 'This can take a while. You can leave this page.' : l.problem || 'New music is looked up after each scan'}</span>{#if l.running && l.all}<span class="track"><span style="width:{(100 * l.done) / l.all}%"></span></span>{/if}</span>
  {#if l.running}<button type="button" class="f" disabled={busy} onclick={() => act(() => del(path))}>Stop</button>{:else}<button type="button" class="f" disabled={busy} onclick={() => act(() => post(path))}>Look again</button>{/if}</div>{/snippet}
{#snippet results(x: V<X>, one: string)}
  {#if x.found.length}<section class="sec"><h2>Found online</h2><p class="soft">Choose a {one} that is wrong to change or remove it.</p>{@render pics(x.found)}</section>{/if}
  {#if x.bare.length}<section class="sec"><h2>Still without a {one}</h2><p class="soft">Nothing certain was found. Choose one to look for its {one} yourself.</p>{@render pics(all ? x.bare : x.bare.slice(0, 16))}{#if x.bare.length > 16}<div><button type="button" class="p" style="padding:0 22px" onclick={() => (all = !all)}>{all ? 'Show fewer' : `Show all ${x.bare.length}`}</button></div>{/if}</section>{/if}
{/snippet}
{#snippet same(x: V<X>, title: string, text: string, none: string, joined: string, path: string)}
  <section class="sec"><h2>{title}</h2><p class="soft">{x.same.length ? text : none}</p>
    <ul class="same">{#each x.same as g (key(g))}<li class="panel"><fieldset><legend class="hid">Which one stays?</legend>{#each g as a (a.id)}<div class="r" class:off={out[a.id]}><label><input type="radio" name={key(g)} checked={stays(g) === a.id} onchange={() => { keep[key(g)] = a.id; out[a.id] = false }}><span class="art">{@render pic(a)}</span><span style="min-width:0"><b class="cut" style="display:block">{a.name}</b><span class="small soft cut" style="display:block">{about(a)}</span></span></label>
        {#if stays(g) === a.id}<span class="num">Stays</span>{:else if g.length > 2}<button type="button" class="f" aria-pressed={!!out[a.id]} onclick={() => (out[a.id] = !out[a.id])}>{out[a.id] ? 'Left out' : 'Leave out'}</button>{/if}</div>{/each}</fieldset>
      <div class="row" style="gap:10px"><button type="button" class="f solid" disabled={busy || !others(g).length} onclick={() => join(g)}>Join</button><button type="button" class="f" disabled={busy} onclick={() => act(() => post(path === '/joins/' ? '/apart' : '/artistsapart', { from: g.map((a) => a.id) }))}>These are different</button></div></li>{/each}</ul></section>
  {#if x.joins.length}<section class="sec"><h2>{joined}</h2><ul class="list">{#each x.joins as j (j.id)}<li class="r">{#if path === '/joins/'}<Cover id={j.to} size={48} />{:else}<Face of={{ id: j.id, name: j.name }} />{/if}<span style="flex:1;min-width:0"><b class="cut" style="display:block">{j.name}</b><span class="small soft cut" style="display:block">{many(j.songs, 'song')}, now part of {j.into}</span></span><button type="button" class="f" disabled={busy} onclick={() => act(() => del(path + j.id), 'Split again')}>Split</button></li>{/each}</ul></section>{/if}
{/snippet}

<div class="subs" role="group" aria-label="Tidy up">{#each [['songs', 'Songs'], ['covers', 'Covers'], ['albums', 'Albums'], ['artists', 'Artists']] as const as [k, t]}<button type="button" aria-pressed={sub === k} onclick={() => go(k)}>{t}</button>{/each}</div>
{#if error}<p class="err" role="alert">{error}</p>{/if}
{#if sub === 'songs'}
  <Found {on} />
{:else if sub === 'covers'}
  <section class="sec"><h2>Missing covers</h2>
    <div><Switch title="Look for missing covers online" sub="Sends the name and artist of albums without a cover to musicbrainz.org, and fetches pictures from the Cover Art Archive. They are kept on this server; your music files are not changed." {on} set={(x) => act(() => put('/server', { onlineCovers: x }))} />
      {#if on}{@render progress(look, 'cover', '/covers', 'Checking which albums have no cover')}{/if}</div></section>
  {#if v}{@render results(v, 'cover')}{/if}
{:else if sub === 'albums'}
  {#if v}{@render same(v, 'Albums that may be the same', 'Small differences in the files’ tags split these. Choose the one to keep; the others become part of it. You can split them again.', 'None. You can still join albums yourself from an album’s menu.', 'Joined albums', '/joins/')}{/if}
{:else}
  <section class="sec"><h2>Artist pictures</h2>
    <div><Switch title="Look for artist pictures online" sub="Sends artist names to musicbrainz.org, with an album’s name when two artists share one, and fetches free pictures from Wikimedia Commons with the photographer’s name. Kept on this server." on={facesOn} set={(x) => act(() => put('/server', { onlineFaces: x }))} />
      {#if facesOn}{@render progress(faces, 'picture', '/faces', 'Checking which artists have no picture')}{/if}</div></section>
  {#if w}
    {@render same(w, 'Artists that may be the same', 'Choose the name to keep. Songs, favourites and plays move with it, and you can split them again.', 'None. You can still join artists yourself from an artist’s menu.', 'Joined artists', '/artistjoins/')}
    {@render results(w, 'picture')}
  {/if}
{/if}

<style>
  b { font-size: 16px; line-height: 22px; font-weight: 500 }
  .subs { display: flex; gap: 28px; border-bottom: 1px solid rgba(255,255,255,.14) }
  .subs button { border: 0; background: none; min-height: 48px; padding: 0; font: 500 16px Roboto, system-ui, sans-serif; color: #b3b3b3; cursor: pointer; box-shadow: none; margin-bottom: -1px }
  .subs button:hover { color: #fff }
  .subs button[aria-pressed=true] { color: #fff; box-shadow: inset 0 -2px #fff }
  .track { display: block; height: 6px; border-radius: 3px; background: rgba(255,255,255,.16); overflow: hidden; margin-top: 10px }
  .track span { display: block; height: 100%; background: #fff; transition: width .4s }
  .pics { list-style: none; margin: 0; padding: 0; display: grid; grid-template-columns: repeat(auto-fill, minmax(128px, 1fr)); gap: 20px }
  .pics button { all: unset; display: flex; flex-direction: column; width: 100%; cursor: pointer; border-radius: 8px }
  .pics .mid { text-align: center }
  .pics button:focus-visible { outline: 2px solid #fff; outline-offset: 4px }
  .pics button:hover { opacity: .8 }
  .pics li { min-width: 0 }
  .t { font-size: 15px; line-height: 20px; font-weight: 500; margin-top: 10px }
  .same { list-style: none; margin: 0; padding: 0; display: grid; grid-template-columns: repeat(auto-fill, minmax(min(480px, 100%), 1fr)); gap: 14px }
  .same > li { display: flex; flex-direction: column; justify-content: space-between; gap: 14px; min-width: 0 }
  .art { width: 48px; flex: none }
  fieldset { border: 0; margin: 0 -10px; padding: 0; min-width: 0 }
  .r label { display: flex; align-items: center; gap: 14px; flex: 1; min-width: 0; min-height: 48px; cursor: pointer }
  .off label { opacity: .45 }
  input[type=radio] { width: 20px; height: 20px; accent-color: #fff; flex: none; margin: 0 }
</style>
