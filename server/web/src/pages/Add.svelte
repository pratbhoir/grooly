<script lang="ts">
  import { get, many, post, type Request, type Song, type Want } from '../api'
  import { me, notes, router, trying } from '../state.svelte'
  import Cover from '../parts/Cover.svelte'
  import Icon from '../parts/Icon.svelte'
  import Mosaic from '../parts/Mosaic.svelte'
  import Switch from '../parts/Switch.svelte'
  import Tabs from '../parts/Tabs.svelte'
  import RequestView from '../parts/RequestView.svelte'
  import Stages from '../parts/Stages.svelte'
  import Tracked from '../parts/Tracked.svelte'
  import { group, inTracked, isTracked, line, needs, tracking, when } from '../requests'
  type Row = Want & { state: 'have' | 'choose' | 'need'; found: Song[] | null; off?: boolean }
  type Release = { title: string; kind: string; year: string; picture: string; link: string }
  type Look = { name: string; source: string; link: string; many: boolean; songs: Row[]; notes: string[]; kind: string; by: string; picture: string; releases: Release[]; fetches: boolean; follow: boolean }
  type T = 'Link' | 'File' | 'List' | 'Mine'
  const query = $derived(new URLSearchParams(router.path.split('?')[1] ?? '')), opened = $derived(query.get('open'))
  let tab = $state<T>('Link'), note = $state(''), following = $state(false), show = $state<'Current' | 'Tracked' | 'Not approved' | 'Archive'>('Current')
  $effect(() => { if (query.get('tab') === 'mine') tab = 'Mine' })
  let link = $state(''), text = $state(''), look = $state<Look | null>(null), busy = $state(false), error = $state(''), playlist = $state(true), all = $state(false), mine = $state.raw<Request[] | null>(null)
  let before = $state<Look | null>(null) // the artist whose album is open
  // Shared from another app: /add?url=… or /add?text=…
  const shared = new URLSearchParams(location.search)
  const given = shared.get('url') || shared.get('text') || ''
  if (given) { link = given; find(given) }

  async function find(t: string, from: Look | null = null) {
    if (!t.trim() || busy) return
    busy = true
    error = ''
    look = null
    before = from
    all = false
    try { const l = await post<Look>('/requests/look', { text: t }); look = l; playlist = l.many; following = false; note = '' } catch (e) { error = (e as Error).message } finally { busy = false }
  }
  function open(r: Release) { find(r.link, look); scrollTo({ top: 0 }) }
  function back() { look = before; playlist = look?.many ?? true; clear(false) }
  function clear(everything = true) { before = null; error = ''; all = false; if (everything) look = null }
  const first = $derived(look?.releases.length ? 5 : 12) // an artist's albums should not be far down
  const shelves = $derived(look ? [['Albums', look.releases.filter((r) => r.kind === 'Album')] as const, ['Singles and EPs', look.releases.filter((r) => r.kind !== 'Album')] as const].filter(([, l]) => l.length) : [])
  async function file(f?: File | null) {
    if (!f) return
    if (f.size > 3e6) { error = 'This file is too large to be a list of songs.'; return }
    await find(await f.text())
    if (look) look.name = f.name.replace(/\.[^.]+$/, '')
  }
  const count = (s: Row['state']) => look!.songs.filter((x) => x.state === s && !x.off).length
  const chosen = $derived(look?.songs.filter((x) => !x.off) ?? [])
  function choose(r: Row, id: string) { r.song = id || '0'; r.state = id ? 'have' : 'need' }
  const missing = $derived(chosen.filter((s) => s.state !== 'have').length)
  async function send() {
    const l = look!
    busy = true
    const q = await trying(() => post<Request>('/requests', { name: l.name || 'My list', source: l.source, link: l.link, playlist, note, picture: l.picture, following: l.follow && following, left: l.songs.filter((x) => x.off).map(({ title, artist, ms }) => ({ title, artist, ms, song: '0' })), songs: chosen.map(({ title, artist, ms, song, album, video }) => ({ title, artist, ms, song, album, video })) }))
    busy = false
    if (!q) return
    me.refresh()
    notes.say(q.state === 'ready' ? 'Your playlist is ready' : q.state === 'asked' ? 'Asked. The owner will look at it.' : q.coming ? `Approved. ${many(q.coming, 'song')} will be downloaded.` : 'Approved. Songs join when their files are here.')
    clear()
    link = text = ''
    if (q.state === 'ready' && q.playlist !== '0') router.go('/playlist/' + q.playlist)
    else router.go('/add?tab=mine&open=' + q.id)
  }
  const refresh = () => get<Request[]>('/requests/mine').then((l) => (mine = l)).catch((e) => (error = e.message))
  const arriving = $derived(!!mine?.some((r) => r.coming)) // on its own, so that a new list does not start the effect again
  $effect(() => { if (tab === 'Mine') { refresh(); const t = setInterval(refresh, arriving ? 4000 : 15000); return () => clearInterval(t) } })
  const mode = (r: Request) => { const g = group(r); return g === 'Archive' ? 'Archive' : g === 'Rejected' ? 'Not approved' : 'Current' }
  const has = (r: Request, k: typeof show) => (k === 'Tracked' ? inTracked(r) : mode(r) === k)
  const shown = $derived(mine?.filter((r) => has(r, show)) ?? [])
  let over_ = $state(false)
</script>

{#snippet hole(s: number)}<span style="width:{s}px;height:{s}px;border-radius:6px;border:1px dashed rgba(255,255,255,.4);flex:none"></span>{/snippet}

{#snippet top(l: Look, round: boolean)}
  <div class="top">{#if l.picture}<Cover from={l.picture} size={112} {round} r={10} lazy={false} />{/if}
    <label style="flex:1;min-width:0"><span class="small soft">{[l.source, l.by, l.songs.length ? many(l.songs.length, l.kind === 'artist' ? 'top song' : 'song') : ''].filter(Boolean).join(' · ')}</span><input class="name" aria-label="Name" maxlength="100" bind:value={l.name}></label></div>
{/snippet}

{#snippet result()}
  {#if before && !busy}<div><button type="button" class="f back" onclick={back}><Icon name="back" size={20} />{before.name}</button></div>{/if}
  {#if busy && !look}<p class="empty" role="status">Reading…</p>{/if}
  {#if error}<p class="err" role="alert">{error}</p>{/if}
  {#if look}
    {#each look.notes as n}<p class="panel" style="line-height:24px">{n}</p>{/each}
    {#if look.songs.length}{@const l = look}
      <section class="two res">
        <div style="display:flex;flex-direction:column;gap:22px;min-width:0">
          {@render top(l, l.kind === 'artist')}
          <div><p style="font-size:20px;line-height:28px;font-weight:700;margin-bottom:12px">{count('have') === chosen.length ? 'Everything is already here' : `${count('have')} of ${chosen.length} already here`}</p>
            <div class="split" aria-hidden="true">{#if count('have')}<span style="flex:{count('have')};background:#fff"></span>{/if}{#if count('choose')}<span style="flex:{count('choose')};background:#8c8c8c"></span>{/if}{#if count('need')}<span style="flex:{count('need')};border:1px dashed #9a9a9a"></span>{/if}</div>
            {#if count('choose')}<p class="soft" style="margin-top:12px">{many(count('choose'), 'song')} to check: choose the right one in the list.</p>{/if}</div>
          <Switch title="Make it a playlist" sub={missing ? 'Songs that are here play at once. The others join when they are ready.' : 'It appears in your library.'} on={playlist} set={(v) => (playlist = v)} />
          {#if l.follow}<Switch title="Track this playlist" sub={me.owner ? 'Songs added to it later are downloaded too. Off: only the songs it has now.' : 'Songs added to it later are asked for too, if the owner agrees. Off: only the songs it has now.'} on={following} set={(v) => (following = v)} />{/if}
          {#if missing && !me.owner}<label class="note">A message for the owner (you can leave this empty)<input class="in" maxlength="300" autocomplete="off" bind:value={note}></label>{/if}
          <div><button type="button" class="p solid" disabled={busy || !chosen.length || (!missing && !playlist)} onclick={send}><Icon name="plus" size={22} />{missing ? `Ask for ${many(missing, 'song')}` : 'Make the playlist'}</button></div>
        </div>
        <div class="sec" style="gap:8px"><h2>{l.kind === 'artist' ? 'Top songs' : 'Songs'}</h2><ol class="list">
          {#each all ? l.songs : l.songs.slice(0, first) as r}{@const hit = r.found?.find((s) => s.id === r.song)}
            <li class="r wrapr" class:gone={r.off}>{#if hit}<Cover id={hit.albumId} />{:else}{@render hole(48)}{/if}
              <span style="flex:1;min-width:120px"><span class="cut" style="display:block;font-size:15px;line-height:21px;font-weight:500">{r.title}</span><span class="cut small soft" style="display:block">{r.artist || 'Artist not known'}</span></span>
              {#if r.found?.length && (r.state !== 'have' || r.found.length > 1)}<label><span class="hid">Which song is {r.title}?</span><select class="in" style="height:44px;max-width:260px" value={r.song === '0' ? '' : r.song} onchange={(e) => choose(r, e.currentTarget.value)}><option value="">{r.state === 'choose' ? 'Which one?' : 'None of these'}</option>{#each r.found ?? [] as f}<option value={f.id}>{f.title} · {f.artist} · {f.album}</option>{/each}</select></label>
              {:else}<span class="tag"><Icon name={r.state === 'have' ? 'check' : l.fetches ? 'into' : 'file'} size={20} />{r.state === 'have' ? 'In your library' : l.fetches ? 'Can be downloaded' : 'Needs a file'}</span>{/if}
              {#if l.songs.length > 1}<button type="button" class="i" style="width:44px;height:44px" aria-label="{r.off ? 'Put back' : 'Leave out'} {r.title}" title={r.off ? 'Put back' : 'Leave out'} onclick={() => (r.off = !r.off)}><Icon name={r.off ? 'plus' : 'x'} size={20} /></button>{/if}</li>{/each}
        </ol>{#if l.songs.length > first && !all}<button type="button" class="f" style="align-self:flex-start" onclick={() => (all = true)}>Show all {l.songs.length}</button>{/if}</div>
      </section>
    {:else if look.releases.length}{@render top(look, true)}{/if}
    {#each shelves as [title, l]}<section class="sec" aria-label={title}><div><h2>{title}</h2><p class="small soft">Choose one to see its songs</p></div>
      <div class="g s">{#each l as r (r.link)}<button type="button" class="disc" onclick={() => open(r)}><Cover from={r.picture} size="100%" r={8} /><span class="cut t1" title={r.title}>{r.title}</span><span class="cut small soft">{[r.kind === 'Album' ? '' : r.kind, r.year].filter(Boolean).join(' · ')}</span></button>{/each}</div></section>{/each}
  {/if}
{/snippet}

<header class="head" style="flex-wrap:wrap"><div><h1>Add music</h1><p style="color:#d0d0d0">Paste a link. Grooly finds the songs you have and asks for the rest.</p></div><Tabs label="Add music" tabs={[['Link', 'Link'], ['File', 'File'], ['List', 'Paste a list'], ['Mine', 'My requests']]} bind:value={tab} pick={(k) => { clear(); router.go(k === 'Mine' ? '/add?tab=mine' : '/add', true) }} /></header>
{#if opened && !me.guest}<RequestView id={opened} owner={me.owner} label="My requests" back={() => router.go('/add?tab=mine')} />
{:else if me.guest}<p class="empty">Guests cannot ask for music.</p>
{:else if tab === 'Link'}
  <form class="sec" style="gap:10px" onsubmit={(e) => { e.preventDefault(); find(link) }}>
    <div class="find"><Icon name="link" size={28} /><label for="lnk" class="hid">Link to a song, album, artist or playlist</label><input id="lnk" placeholder="Paste a link here" autocomplete="off" bind:value={link} onpaste={(e) => { const t = e.clipboardData?.getData('text') ?? ''; if (!link && t.includes('://')) { e.preventDefault(); link = t.trim().replace(/\s+/g, ' '); find(link) } }}>{#if link}<button type="button" class="i" style="width:44px;height:44px" aria-label="Clear" onclick={() => { link = ''; clear() }}><Icon name="x" /></button>{/if}<button class="p solid" disabled={busy || !link.trim()}>Find</button></div>
    <p class="small soft">Songs, albums, artists and playlists from YouTube, YouTube Music and Spotify. Paste several links to ask for them together.</p>
  </form>
  {@render result()}
{:else if tab === 'File'}
  <label class="drop" class:over={over_} ondragover={(e) => { e.preventDefault(); over_ = true }} ondragleave={() => (over_ = false)} ondrop={(e) => { e.preventDefault(); over_ = false; file(e.dataTransfer?.files[0]) }}><Icon name="file" size={30} /><span style="flex:1;min-width:200px"><span style="display:block;font-size:17px;line-height:24px;font-weight:500">Drop a playlist file here, or choose one</span><span class="small soft">CSV, M3U, or text with one song on each line</span></span><span class="p" aria-hidden="true">Choose a file</span><input class="hid" type="file" accept=".csv,.m3u,.m3u8,.txt,text/*" onchange={(e) => file(e.currentTarget.files?.[0])}></label>
  {@render result()}
{:else if tab === 'List'}
  <form class="sec" onsubmit={(e) => { e.preventDefault(); find(text) }}><label for="txt" style="font-weight:500">One song on each line</label><textarea id="txt" class="in" placeholder="Artist - Song" bind:value={text}></textarea><div><button class="p solid" disabled={busy || !text.trim()}><Icon name="search" size={22} />Find these songs</button></div></form>
  {@render result()}
{:else}
  {#if error}<p class="err" role="alert">{error}</p>{/if}
  {#if mine && !mine.length}<p class="empty">You have not asked for anything yet.</p>{/if}
  {#if mine?.length}<div class="tabs" role="group" aria-label="Show my requests">{#each ['Current', 'Tracked', 'Not approved', 'Archive'] as const as k}<button type="button" class="f" aria-pressed={show === k} onclick={() => (show = k)}>{k} <span style="opacity:.7;margin-left:4px">{mine.filter((r) => has(r, k)).length}</span></button>{/each}</div>
    {#if !shown.length}<p class="empty">{show === 'Tracked' ? 'No playlist is tracked. Switch it on when you ask for one, or later in the request.' : 'Nothing here.'}</p>{/if}{/if}
  <ol class="cards">{#each shown as r (r.id)}
    <li class="panel"><a href="/add?tab=mine&open={r.id}" aria-label="Open {r.name}" style="display:flex">{#if r.picture && r.covers.length < 4}<Cover from={r.picture} size={88} r={10} />{:else}<Mosaic covers={r.covers} size={88} r={10} />{/if}</a>
      <div style="flex:1 1 260px;min-width:0;display:flex;flex-direction:column;gap:8px"><div><h2 style="font-size:20px;line-height:27px;overflow-wrap:anywhere">{r.name}</h2><p class="small soft">{r.source} · {many(r.total, 'song')} · asked {when(r.created)}</p>{#if isTracked(r) || r.wanted}<p style="margin-top:8px"><Tracked {r} /></p>{/if}</div>
        {#if r.state === 'approved' || r.state === 'ready'}<div style="max-width:560px"><Stages {r} /></div>{/if}
        <p class="small" style="color:#ddd">{r.state === 'asked' ? 'Waiting for the owner · ' : ''}{line(r)}{#if needs(r, me.owner)}<span style="color:#f5c56b">{' · '}{needs(r, me.owner)}</span>{/if}</p>{#if show === 'Tracked' && tracking(r, me.owner)}<p class="small soft">{tracking(r, me.owner)}</p>{#if r.trouble}<p class="small" style="color:#f5c56b">{r.trouble}</p>{/if}{/if}</div>
      <div class="row" style="gap:8px">{#if r.playlist !== '0' && r.here}<a class="p" href="/playlist/{r.playlist}"><Icon name="play" size={22} />Playlist</a>{/if}<a class="p" class:solid={r.state !== 'asked'} href="/add?tab=mine&open={r.id}">Open</a></div></li>{/each}</ol>
{/if}

<style>
  .find { display: flex; align-items: center; gap: 14px; min-height: 72px; border-radius: 20px; background: #1d1d1d; border: 1px solid rgba(255,255,255,.2); padding: 0 12px 0 22px }
  .find:focus-within { border-color: #fff }
  .find input { flex: 1; min-width: 0; height: 70px; border: 0; background: none; color: #fff; font: 500 18px Roboto, system-ui, sans-serif; outline: 0 }
  .find .p { padding: 0 20px }
  .res { grid-template-columns: minmax(0, 1fr) minmax(0, 1.35fr); gap: 56px }
  .top { display: flex; align-items: center; gap: 20px }
  .back { display: inline-flex; align-items: center; gap: 8px; max-width: 100% }
  .disc { display: flex; flex-direction: column; min-width: 0; border: 0; padding: 0; background: none; color: #fff; font: inherit; text-align: start; cursor: pointer; border-radius: 8px }
  .disc:focus-visible { outline: 2px solid #fff; outline-offset: 4px }
  .disc:hover .t1 { text-decoration: underline }
  .t1 { max-width: 100%; font-size: 15px; line-height: 20px; font-weight: 500; margin-top: 12px }
  .name { display: block; width: 100%; border: 0; border-bottom: 1px solid rgba(255,255,255,.3); background: none; color: #fff; font: 900 30px/40px Roboto, system-ui, sans-serif; padding: 2px 0 }
  .split { display: flex; gap: 2px; height: 14px; border-radius: 7px; overflow: hidden }
  .tag { display: flex; align-items: center; gap: 8px; font-size: 14px; color: #ddd; flex: none }
  .wrapr { flex-wrap: wrap }
  textarea { height: 200px; padding: 14px 16px; line-height: 24px; resize: vertical }
  .drop { display: flex; align-items: center; gap: 18px; flex-wrap: wrap; border-radius: 18px; border: 1px dashed rgba(255,255,255,.42); padding: 22px 24px; cursor: pointer }
  .drop { position: relative }
  .drop:focus-within { outline: 2px solid #fff; outline-offset: 3px }
  .over { background: rgba(255,255,255,.1) }
  .cards { list-style: none; margin: 0; padding: 0; display: flex; flex-direction: column; gap: 14px }
  .cards > li { display: flex; gap: 20px; align-items: center; flex-wrap: wrap }
  .gone > :global(:not(button)) { opacity: .45 }
  .note { display: flex; flex-direction: column; gap: 8px; font-size: 15px; font-weight: 500 }
  @media (max-width: 1180px) { .res { grid-template-columns: minmax(0, 1fr); gap: 36px } }
</style>
