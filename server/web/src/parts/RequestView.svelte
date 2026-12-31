<script lang="ts">
  // One request: every song with how far it is, and what happened. The owner decides here; the person who asked follows it.
  import { del, get, many, post, type Detail, type Fetching, type Piece } from '../api'
  import { asks, me, notes, over as overlay, player, trying } from '../state.svelte'
  import { canDelete, everyHours, happened, isCancel, isTracked, line, needs, over, when, word, type Mode } from '../requests'
  import Approve from './Approve.svelte'
  import Cover from './Cover.svelte'
  import DeleteRequests from './DeleteRequests.svelte'
  import Icon from './Icon.svelte'
  import Mosaic from './Mosaic.svelte'
  import PutAway from './PutAway.svelte'
  import Recording from './Recording.svelte'
  import Reject from './Reject.svelte'
  import Sheet from './Sheet.svelte'
  import Stages from './Stages.svelte'
  import Switch from './Switch.svelte'
  import TrackHow from './TrackHow.svelte'
  import Tracked from './Tracked.svelte'
  import Who from './Who.svelte'
  let { id, owner, label = 'All requests', back }: { id: string; owner: boolean; label?: string; back: () => void } = $props()

  type Show = 'All' | 'Ready' | 'Coming' | 'Needs you' | 'Added later' | 'Left out'
  let d = $state.raw<Detail | null>(null), f = $state.raw<Fetching | null>(null), error = $state(''), show = $state<Show>('All'), picking = $state(''), sheet = $state<'' | 'approve' | 'reject' | 'fewer' | 'away' | 'delete'>(''), missed = $state.raw<{ mode: Mode; songs: number; names: string[] } | null>(null), switching = $state(false), off = $state<Record<string, boolean>>({}), checking = $state(false), most = $state(200)
  async function load() {
    try { [d, f] = await Promise.all([get<Detail>('/requests/' + id), owner ? get<Fetching>('/downloads') : null]); error = '' } catch (e) { error = (e as Error).message }
  }
  $effect(() => { id; d = null; show = 'All'; picking = ''; load() })
  const lively = $derived(!!d && d.request.state === 'approved' && !d.still && !d.request.held && d.songs.some((p) => ['waiting', 'getting', 'placed'].includes(p.state)))
  $effect(() => { const t = setInterval(load, lively ? 1500 : 8000); return () => clearInterval(t) })
  const act = async (fn: () => Promise<unknown>, done?: string) => { await trying(fn, done); asks.refresh(); await load() }
  const to = (what: string, body: unknown = {}, done?: string) => act(() => post(`/requests/${id}/${what}`, body), done)

  const sorts: Record<Show, (p: Piece) => boolean> = {
    All: () => true, Ready: (p) => !!p.song, Coming: (p) => ['waiting', 'getting', 'placed'].includes(p.state) || (!owner && p.state === 'file'),
    'Needs you': (p) => p.state === 'look' || p.reported || p.state === 'file', 'Added later': (p) => p.state === 'asked', 'Left out': (p) => p.state === 'left',
  }
  const decided = $derived(d?.request.state === 'approved' || d?.request.state === 'ready')
  const tabs = $derived((Object.keys(sorts) as Show[]).filter((k) => (owner || k !== 'Needs you') && (decided || k === 'All' || k === 'Ready')).map((k) => [k, d?.songs.filter(sorts[k]).length ?? 0] as const).filter(([k, n]) => n || k === 'All' || k === show))
  const list = $derived(d?.songs.filter(sorts[show]) ?? [])
  const ready = $derived(d?.songs.flatMap((p) => (p.song?.playable ? [p.song] : [])) ?? [])
  const now = $derived(d?.songs.find((p) => p.state === 'getting') ?? null)
  const start = (n: number) => { const r = d!.request; player.start(ready, n, { title: r.name, href: r.playlist !== '0' ? '/playlist/' + r.playlist : location.pathname + location.search, kind: 'playlist' }, false) }
  const play = (p: Piece) => (player.song?.id === p.song!.id ? player.toggle() : start(ready.findIndex((s) => s.id === p.song!.id)))
  const base = (p: string) => p.split(/[\\/]/).pop()
  const one = $derived(d?.songs.find((p) => p.path)?.path ?? '')
  const colour = { plain: '#c4c4c4', live: '#a9c7f3', warn: '#f5c56b' }

  async function check() {
    checking = true
    const g = await trying(() => post<{ here: number; coming: number; asked: number }>(`/requests/${id}/check`))
    checking = false
    if (g) { const n = g.here + g.coming + g.asked; notes.say(n ? `${many(n, 'new song')} found` : 'No new songs') }
    load()
  }
  // Switched on later: the playlist may have got songs in the meantime, and it is for the person to say if they want those.
  async function track(mode: Mode) {
    const r = d!.request
    if (switching) return
    if (!mode || r.follow || r.state === 'asked') return to('follow', { mode })
    switching = true
    const a = await trying(() => get<{ songs: number; names: string[] }>(`/requests/${id}/added`))
    if (a?.songs) missed = { mode, ...a }
    else if (a) await to('follow', { mode }, 'This playlist is tracked now')
    switching = false
  }
  async function begin(what: 'skip' | 'take') {
    const m = missed!
    switching = true
    if (await trying(() => post(`/requests/${id}/follow`, { mode: m.mode, missed: what }), 'This playlist is tracked now')) missed = null
    await load()
    switching = false
  }
  const stop = () => (overlay.ask = { title: 'Stop the rest?', text: 'Songs that are not here yet are left out. You can still get each one later.', button: 'Stop the rest', run: () => to('stop', {}, 'The rest is left out') })
  const wants = $derived(d?.songs.filter((p) => !p.song) ?? []), kept = $derived(wants.filter((p) => !off[p.id]))
  async function again() {
    if (await trying(() => post(`/requests/${id}/again`, { leave: wants.filter((p) => off[p.id]).map((p) => p.id) }), 'Asked again. The owner will look at it.')) { sheet = ''; off = {}; load() }
  }
</script>

<div class="roomy"><button type="button" class="f back" onclick={back}><Icon name="back" size={20} />{label}</button></div>
{#if error}<p class="err" role="alert">{error}</p>{/if}
{#if !d && !error}<p class="empty" role="status">Reading…</p>{/if}
{#if d}{@const r = d.request}
  <header class="top"><span class="art">{#if r.picture}<Cover from={r.picture} size="100%" r={14} lazy={false} />{:else}<Mosaic covers={r.covers} size="100%" r={14} />{/if}</span>
    <div class="about"><h1>{r.name}</h1>
      <p class="by"><Who name={r.by} size={32} /><span><b>{r.by === me.user?.name ? 'You' : r.by}</b> <span class="soft">asked {when(r.created)} · {r.source}</span></span></p>
      {#if isTracked(r) || r.wanted}<p><Tracked {r} /></p>{/if}
      {#if r.note}<p style="overflow-wrap:anywhere">“{r.note}”</p>{/if}
      <div class="far">{#if decided}<Stages {r} h={8} now={now ? now.percent / 100 : 0} />{/if}<p class="small" style="color:#ddd">{r.state === 'asked' && !owner ? 'Waiting for the owner · ' : ''}{line(r, d.still, now ? 1 : 0)}{#if needs(r, owner)}<span class="warn">{' · '}{needs(r, owner)}</span>{/if}</p>
        {#if r.held && r.state === 'approved'}<p class="small soft">{owner ? 'You paused this request.' : 'The owner paused this request.'}</p>{:else if d.still === 'paused' && r.waiting}<p class="small soft">All downloads are paused.</p>{:else if d.still === 'blocked' && r.waiting}<p class="small soft">{owner && f?.problem ? f.problem : 'Downloads are waiting. They go on by themselves.'}</p>{/if}</div>
      <div class="row" style="gap:10px">
        {#if owner && r.state === 'asked'}<button type="button" class="p solid" onclick={() => (sheet = 'approve')}><Icon name="check" size={22} />Look and approve</button><button type="button" class="p" onclick={() => (sheet = 'reject')}>Reject</button>{/if}
        {#if ready.length}<button type="button" class="p" class:solid={r.state !== 'asked' || !owner} onclick={() => start(0)}><Icon name="play" size={22} />Play {many(ready.length, 'ready song')}</button>{/if}
        {#if r.by === me.user?.name && r.playlist !== '0' && r.here}<a class="p" href="/playlist/{r.playlist}">Open the playlist</a>{/if}
        {#if owner && r.state === 'approved' && r.waiting}<button type="button" class="p" onclick={() => to(r.held ? 'continue' : 'pause')}><Icon name={r.held ? 'play' : 'pause'} size={20} />{r.held ? 'Continue' : 'Pause'}</button>{/if}
        {#if owner && r.state === 'approved' && r.waiting + r.look + r.files}<button type="button" class="p" onclick={stop}>Stop the rest</button>{/if}
        {#if owner && r.state === 'declined'}<button type="button" class="p" onclick={() => to('reopen', {}, 'It waits for you again')}>Reopen</button>{/if}
        {#if !owner && r.state === 'declined'}<button type="button" class="p" onclick={() => { off = {}; sheet = 'fewer' }}>Choose fewer and ask again</button>{/if}
        {#if !owner && r.state === 'asked'}{#if wants.length > 1}<button type="button" class="p" onclick={() => { off = {}; sheet = 'fewer' }}>Change songs</button>{/if}{/if}
        {#if r.archived}<button type="button" class="p" onclick={() => to('restore', {}, 'Brought back')}>Bring back</button>{:else if over(r)}<button type="button" class="p" onclick={() => (isTracked(r) ? (sheet = 'away') : to('archive', {}, 'Archived'))}>Archive</button>{/if}
        {#if canDelete(r, owner)}<button type="button" class="p" onclick={() => (sheet = 'delete')}><Icon name="trash" size={20} />{isCancel([r], owner) ? 'Cancel' : 'Delete'}</button>{/if}
      </div></div></header>

  {#if r.new}<section class="panel row news"><Icon name="into" size={26} /><div style="flex:1;min-width:220px"><b>{many(r.new, 'song was', 'songs were')} added to the playlist</b><p class="small soft">{owner ? `${r.by === me.user?.name ? 'They came after your request' : `${r.by} asked for the playlist before`}. Get ${r.new === 1 ? 'it' : 'them'} too?` : 'The owner will look at them.'}</p></div>{#if owner}<button type="button" class="p solid" onclick={() => (sheet = 'approve')}>Look and approve</button><button type="button" class="p" onclick={() => (sheet = 'reject')}>No thanks</button>{/if}</section>{/if}

  {#if owner && decided && r.wanted}<section class="panel wish"><div class="row" style="gap:14px"><Icon name="track" size={26} /><div style="flex:1;min-width:220px"><b>{r.by} would like this playlist tracked</b><p class="small soft">You switched it off before. What should happen to songs that are added to it later?</p></div></div><TrackHow value={null} set={track} busy={switching} /></section>{/if}

  <div class="parts">
    <section class="sec" aria-label="Songs" style="gap:12px">
      {#if tabs.length > 1}<div class="tabs" role="group" aria-label="Show songs">{#each tabs as [k, n] (k)}<button type="button" class="f" aria-pressed={show === k} onclick={() => (show = k)}>{k} <span class="count">{n}</span></button>{/each}</div>{/if}
      {#if !list.length}<p class="soft">Nothing here now.</p>{/if}
      <ol class="list">{#each list.slice(0, most) as p (p.id)}{@const [say, mood] = word(p, r, d.still, owner)}{@const playing = !!p.song && player.song?.id === p.song.id}
        <li><div class="r song">{#if p.song?.playable}<button type="button" class="cv" aria-label="{playing && player.playing ? 'Pause' : 'Play'} {p.title}" onclick={() => play(p)}><Cover id={p.song.albumId} /><span class="on" class:playing><Icon name={playing && player.playing ? 'pause' : 'play'} /></span></button>{:else}<span class="hole"><Icon name="bars" size={20} /></span>{/if}
          <span class="words"><span class="cut t">{p.title}</span><span class="cut small soft">{p.artist || 'Artist not known'}</span>{#if p.state === 'getting'}<span class="going" aria-hidden="true"><span class:busy={!p.percent} style="width:{Math.max(p.percent, 6)}%"></span></span>{/if}{#if owner && p.why}<span class="small why">{p.why}</span>{/if}</span>
          <span class="say" style="color:{colour[mood]}">{say}{p.swap ? ', to replace this one' : ''}</span>
          {#if decided}<span class="acts">{#if owner}
              {#if p.state === 'got' && f?.on}{#if p.reported}<button type="button" class="f" onclick={() => act(() => post(`/requests/songs/${p.id}/wrong`, { on: false }), 'It stays')}>It is right</button>{/if}<button type="button" class="f" class:quiet={!p.reported} aria-expanded={picking === p.id} onclick={() => (picking = picking === p.id ? '' : p.id)}>Wrong song?</button>{/if}
              {#if p.state === 'look' || p.state === 'file'}<button type="button" class="f" aria-expanded={picking === p.id} onclick={() => (picking = picking === p.id ? '' : p.id)}>{p.state === 'file' ? 'Add a file' : 'Choose'}</button>{/if}
              {#if p.state === 'look'}<button type="button" class="f" onclick={() => act(() => post('/downloads/' + p.id), 'Trying again')}>Try again</button>{/if}
              {#if ['look', 'file', 'waiting', 'getting'].includes(p.state)}<button type="button" class="f quiet" onclick={() => act(() => del('/downloads/' + p.id), p.swap ? 'The song stays as it is' : 'Left out')}>{p.swap ? 'Keep this one' : 'Leave out'}</button>{/if}
              {#if p.state === 'left'}<button type="button" class="f quiet" onclick={() => act(() => post('/downloads/' + p.id), 'It is wanted again')}>Get it after all</button>{/if}
            {:else if p.state === 'got'}<button type="button" class="f quiet" onclick={() => act(() => post(`/requests/songs/${p.id}/wrong`, { on: !p.reported }), p.reported ? 'Taken back' : 'The owner was told')}>{p.reported ? 'It is right' : 'Wrong song?'}</button>{/if}</span>{/if}</div>
          {#if picking === p.id}<Recording {p} online={!!f?.on} close={() => (picking = '')} done={load} />{/if}</li>{/each}</ol>
      {#if list.length > most}<button type="button" class="f" style="align-self:flex-start" onclick={() => (most += 400)}>Show more</button>{/if}
    </section>

    <aside>
      {#if d.canFollow && r.state !== 'declined' && !(owner && decided && r.wanted)}<section class="panel side"><h2>Track this playlist</h2>
        {#if owner && !decided}<p class="small soft">{r.wanted ? `${r.by} would like this. You decide when you approve the songs.` : `${r.by} did not ask for this. You can still switch it on after you approve the songs.`}</p>
        {:else if owner}<TrackHow value={r.follow} set={(m) => { if (m !== r.follow) track(m) }} busy={switching} />
        {:else if !decided}<Switch title="Get songs added later" sub={r.wanted ? 'The owner decides about this together with the songs' : 'Only the songs it has now'} on={r.wanted} set={(on) => to('follow', { mode: on ? 'ask' : '' })} />
        {:else if r.wanted}<p class="small soft">You asked for tracking. The owner has not answered yet.</p><div><button type="button" class="f" onclick={() => to('follow', { mode: '' }, 'Taken back')}>Take it back</button></div>
        {:else if r.stopped}<p class="small soft">The owner chose not to track this playlist. Songs added to it later are not noticed.</p><div><button type="button" class="f" onclick={() => to('follow', { mode: 'ask' }, 'The owner was asked')}>Ask the owner to track it</button></div>
        {:else}<Switch title="Get songs added later" sub={r.follow === 'auto' ? 'New songs come by themselves' : r.follow ? 'The owner is asked about new songs' : 'Songs added to the playlist later are not noticed'} on={!!r.follow} set={(on) => track(on ? 'ask' : '')} />{/if}
        {#if switching}<p class="small soft" role="status">Reading the playlist…</p>{/if}
        {#if isTracked(r)}<p class="small soft">{r.follow === 'auto' ? `Up to ${d.weekly} new songs a week. More than that ${owner ? 'waits for you' : 'waits for the owner'}. ` : ''}Grooly looks {everyHours(d.hours)}. {r.checked ? `Last time ${when(r.checked)}.` : 'The first look comes soon.'} Songs taken off the playlist stay here.</p>
            {#if r.trouble}<p class="small warn">{r.trouble}</p>{/if}
            {#if r.long}<p class="small warn">Spotify shows only the first 100 songs of a playlist. Songs added after those are not seen.</p>{/if}
            <div><button type="button" class="f" disabled={checking} onclick={check}>{checking ? 'Looking…' : 'Check now'}</button></div>{/if}</section>{/if}
      {#if owner && decided && (one || r.waiting)}<section class="panel side"><h2>Where the files are</h2><div><p class="small soft">New songs go to</p><p class="path">{d.folder}</p></div>{#if one}<div><p class="small soft">For example</p><p class="path">{base(one)}</p></div>{/if}</section>{/if}
      <section class="panel side"><h2>What happened</h2><ol class="told">{#each [...d.events].reverse() as e, i (i)}<li><span class="dot"></span><span style="min-width:0;overflow-wrap:anywhere">{happened(e, me.user?.name ?? '', r.by)}<span class="small soft" style="display:block">{when(e.at).replace(/^\w/, (c) => c.toUpperCase())}</span></span></li>{/each}</ol></section>
    </aside>
  </div>

  {#if sheet === 'approve'}<Approve {r} {f} close={() => { if (sheet === 'approve') sheet = '' }} done={() => { asks.refresh(); load() }} reject={() => (sheet = 'reject')} />
  {:else if sheet === 'reject'}<Reject {r} close={() => (sheet = '')} done={() => { asks.refresh(); load() }} />
  {:else if sheet === 'delete'}<DeleteRequests l={[r]} close={() => (sheet = '')} done={back} />
  {:else if sheet === 'away'}<PutAway {r} close={() => (sheet = '')} done={load} />
  {:else if sheet === 'fewer'}<Sheet title={r.state === 'declined' ? 'Ask again' : 'Change songs'} sub="Take out what you can do without." wide close={() => (sheet = '')}>
      <div class="row" style="justify-content:space-between"><b>{kept.length} of {many(wants.length, 'song')} chosen</b><button type="button" class="f" onclick={() => { const none = kept.length > 0; off = Object.fromEntries(wants.map((p) => [p.id, none])) }}>{kept.length ? 'Choose none' : 'Choose all'}</button></div>
      <ol class="list fewer">{#each wants as p (p.id)}<li><label class="r"><input type="checkbox" checked={!off[p.id]} onchange={(e) => (off[p.id] = !e.currentTarget.checked)}><span class="words"><span class="cut t">{p.title}</span><span class="cut small soft">{p.artist}</span></span></label></li>{/each}</ol>
      <div class="row" style="gap:10px"><button type="button" class="p solid" disabled={!kept.length} onclick={again}>Ask for {many(kept.length, 'song')}</button><button type="button" class="p" onclick={() => (sheet = '')}>Go back</button></div></Sheet>{/if}

  {#if missed}{@const m = missed}<Sheet title={many(m.songs, 'song was', 'songs were') + ' added meanwhile'} sub={m.names.map((n) => `“${n}”`).join(', ') + (m.songs > m.names.length ? ` and ${m.songs - m.names.length} more` : '')} close={() => (missed = null)}>
      <p style="line-height:24px">The playlist got {m.songs === 1 ? 'this song' : 'these'} while it was not tracked. {m.mode === 'auto' ? `Get ${m.songs === 1 ? 'it' : 'them'} too?` : owner ? `Do you want to see ${m.songs === 1 ? 'it' : 'them'} too?` : `Ask for ${m.songs === 1 ? 'it' : 'them'} too?`}</p>
      <div class="row" style="gap:10px;flex-wrap:wrap"><button type="button" class="p solid" disabled={switching} onclick={() => begin('skip')}>Only from now on</button><button type="button" class="p" disabled={switching} onclick={() => begin('take')}>{m.mode === 'auto' ? 'Get those too' : owner ? 'Show me those too' : 'Ask for those too'}</button></div></Sheet>{/if}
{/if}

<style>
  b { font-weight: 500 }
  .back { display: inline-flex; align-items: center; gap: 8px }
  .top { display: flex; gap: 30px; align-items: center; flex-wrap: wrap }
  .art { width: 184px; flex: none }
  .about { flex: 1 1 420px; min-width: 0; display: flex; flex-direction: column; gap: 14px }
  h1 { overflow-wrap: anywhere }
  .by { display: flex; gap: 12px; align-items: center; line-height: 24px }
  .far { max-width: 640px; display: flex; flex-direction: column; gap: 8px }
  .warn { color: #f5c56b }
  .news { gap: 14px }
  .wish { display: flex; flex-direction: column; gap: 16px }
  .wish > :global(.how) { max-width: 860px }
  .parts { display: grid; grid-template-columns: minmax(0, 1fr) minmax(300px, 380px); gap: 44px; align-items: start }
  aside, .side { display: flex; flex-direction: column; gap: 16px; min-width: 0 }
  .side { gap: 14px }
  h2 { font-size: 18px; line-height: 26px }
  .count { opacity: .7; margin-left: 4px }
  .song { flex-wrap: wrap }
  .words { flex: 1 1 200px; min-width: 0; display: flex; flex-direction: column }
  .t { display: block; font-size: 15px; line-height: 21px; font-weight: 500 }
  .cv { position: relative; border: 0; padding: 0; background: none; border-radius: 6px; cursor: pointer; flex: none; display: flex }
  .on { position: absolute; inset: 0; border-radius: 6px; background: rgba(0,0,0,.45); display: flex; align-items: center; justify-content: center }
  .cv:hover .on, .on.playing { background: rgba(0,0,0,.66) }
  .hole { width: 48px; height: 48px; border-radius: 6px; background: #242424; color: #8f8f8f; display: flex; align-items: center; justify-content: center; flex: none }
  .going { display: block; height: 4px; border-radius: 2px; background: rgba(255,255,255,.16); overflow: hidden; margin-top: 6px; max-width: 360px }
  .going span { display: block; height: 100%; border-radius: 2px; background: #8fb4ea; transition: width .4s }
  .busy { animation: breathe 1.4s ease-in-out infinite alternate }
  @keyframes breathe { from { opacity: .35 } to { opacity: 1 } }
  @media (prefers-reduced-motion: reduce) { .busy { animation: none } }
  .why { color: #ddd; margin-top: 2px }
  .say { font-size: 14px; line-height: 20px; font-variant-numeric: tabular-nums }
  .acts { display: flex; gap: 6px; flex-wrap: wrap }
  .acts:empty { display: none }
  .quiet { background: transparent }
  .path { overflow-wrap: anywhere; line-height: 22px }
  .told { list-style: none; margin: 0; padding: 0; display: flex; flex-direction: column; gap: 14px; max-height: 460px; overflow: auto; font-size: 15px; line-height: 22px }
  .told li { display: flex; gap: 12px }
  .dot { width: 8px; height: 8px; border-radius: 50%; background: #fff; margin-top: 7px; flex: none }
  .fewer { max-height: 46vh; overflow: auto; margin: 0 -10px }
  .fewer label { cursor: pointer; min-height: 56px }
  .fewer input { width: 22px; height: 22px; accent-color: #fff; margin: 0; flex: none }
  @media (max-width: 1180px) { .parts { grid-template-columns: minmax(0, 1fr) } }
  @media (max-width: 760px) { .art { width: 112px } .top { gap: 18px } .words { flex-basis: calc(100% - 62px) } .say, .acts { margin-left: 60px } .say { flex: 1 1 100% } .acts { margin-left: 47px } }
</style>
