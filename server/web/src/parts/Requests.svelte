<script lang="ts">
  // Requests in a list: everyone's for the owner, one's own for others. The owner also sees the song that is being downloaded now.
  import { get, many, post, put, type Fetching, type Request } from '../api'
  import { asks, me, router, trying } from '../state.svelte'
  import { canDelete, group, hour, inTracked, isCancel, isTracked, line, needs, over, tracking, when } from '../requests'
  import Approve from './Approve.svelte'
  import Cover from './Cover.svelte'
  import DeleteRequests from './DeleteRequests.svelte'
  import Icon from './Icon.svelte'
  import Mosaic from './Mosaic.svelte'
  import PutAway from './PutAway.svelte'
  import Reject from './Reject.svelte'
  import Stages from './Stages.svelte'
  import Tracked from './Tracked.svelte'
  import Who from './Who.svelte'
  let { requests, changed }: { requests: Request[]; changed: () => void } = $props()
  const groups = ['Open', 'Ready', 'Tracked', 'Rejected', 'Archive'] as const
  type Group = (typeof groups)[number]
  const show = $derived(asks.show as Group), whose = $derived(me.owner ? asks.whose : 'Mine')
  let f = $state.raw<Fetching | null>(null), looking = $state.raw<Request | null>(null), rejecting = $state.raw<Request | null>(null), away = $state.raw<Request | null>(null), most = $state(30), going = $state.raw<Request[] | null>(null), picked = $state.raw<string[] | null>(null)
  let before = ''
  async function load() {
    if (!me.owner) return
    try {
      const s = await get<Fetching>('/downloads'), now = `${s.waiting} ${s.placed} ${s.failed.length} ${s.now?.id}`
      f = s
      if (before && before !== now) changed()
      before = now
    } catch { /* the page itself says when the server is away */ }
  }
  load()
  const lively = $derived(!!f?.on && !f.paused && (!!f.now || f.waiting + f.placed > 0) && !f.problem)
  $effect(() => { const t = setInterval(load, lively ? 1500 : 10000); return () => clearInterval(t) })
  const still = $derived(f?.on && f.paused ? 'paused' : '')
  const steps = { looking: 'Looking for the right recording', downloading: 'Downloading', adding: 'Adding names and cover' }
  const has = (r: Request, g: string) => (g === 'Tracked' ? inTracked(r) : group(r) === g) // a tracked one is also in its usual place
  const all = $derived(whose === 'Mine' ? requests.filter((r) => r.by === me.user?.name) : requests)
  const count = (g: string) => all.filter((r) => has(r, g)).length
  const list = $derived(all.filter((r) => has(r, show)))
  const may = $derived(list.filter((r) => canDelete(r, me.owner))), chosen = $derived(may.filter((r) => picked?.includes(r.id)))
  const pick = (g: string) => { asks.show = g; most = 30; picked = null }
  const mark = (id: string) => (picked = picked!.includes(id) ? picked!.filter((x) => x !== id) : [...picked!, id])
  const label = (g: string) => (g === 'Rejected' && !me.owner ? 'Not approved' : g)
  const from = $derived(requests.find((r) => r.id === f?.now?.request))
  const act = async (fn: () => Promise<unknown>, done?: string) => { await trying(fn, done); changed(); load() }
  const pause = (paused: boolean) => act(() => put('/downloads', { paused }))
  const open = (r: Request) => router.go('/requests?open=' + r.id)
  const none = $derived({ Open: whose === 'Mine' ? 'Nothing is on its way. Paste a link under Add music to ask for some.' : 'No request needs anything.', Ready: 'No finished requests.', Tracked: 'No playlist is tracked. Switch it on when you ask for one, or later in the request.', Rejected: me.owner ? 'Nothing was rejected.' : 'Every request was approved so far.', Archive: 'The archive is empty. Finished requests move here by themselves.' })
</script>

{#if f?.on && whose === 'Everyone'}{@const s = f}
  {#if s.paused}<section class="panel live"><span class="mark"><Icon name="pause" size={26} /></span><div class="grow"><b>Downloads are paused</b><p class="small soft">Songs that are ready can still be played. Nothing is lost.{s.waiting ? ` ${many(s.waiting, 'song waits', 'songs wait')}.` : ''}</p></div><button type="button" class="p solid" onclick={() => pause(false)}><Icon name="play" size={20} />Continue</button></section>
  {:else if s.problem}<section class="panel live" role="status"><span class="mark"><Icon name={s.until ? 'clock' : 'alert'} size={26} /></span><div class="grow"><b>{s.until ? `Waiting until ${hour(s.until)}` : 'Downloads cannot go on'}</b><p class="small soft">{s.problem}{s.waiting ? ` ${many(s.waiting, 'song waits', 'songs wait')}.` : ''}</p></div><a class="p" href="/server?tab=Downloads">Settings</a></section>
  {:else if s.now}{@const n = s.now}<section class="panel live now" aria-label="Downloading now">{#if from?.picture}<Cover from={from.picture} size={72} r={10} />{:else}<Mosaic covers={from?.covers ?? []} size={72} r={10} />{/if}
      <div class="grow"><div class="names"><span style="min-width:0"><b class="cut" style="display:block;font-size:18px;line-height:25px">{n.title}</b><span class="cut small pale" style="display:block">{n.artist ? n.artist + ' · ' : ''}for “{n.for}”</span></span><b class="percent">{n.percent && n.step === 'downloading' ? n.percent + '%' : ''}</b></div>
        <span class="track" aria-hidden="true"><span class:busy={n.step !== 'downloading' || !n.percent} style="width:{n.step === 'adding' ? 100 : Math.max(n.percent, 8)}%"></span></span><span class="small pale">{steps[n.step]} · {s.waiting > 1 ? `${many(s.waiting - 1, 'more song waits', 'more songs wait')}` : 'the last one'}</span></div>
      <button type="button" class="p" onclick={() => pause(true)}><Icon name="pause" size={20} />Pause all</button></section>
  {:else if s.waiting}<section class="panel live"><span class="mark"><Icon name="clock" size={26} /></span><div class="grow"><b>{many(s.waiting, 'song waits', 'songs wait')}</b><p class="small soft">The next one starts by itself. Songs that did not work are tried again later.</p></div><button type="button" class="p" onclick={() => pause(true)}><Icon name="pause" size={20} />Pause all</button></section>{/if}
{/if}

{#snippet tools()}{#if may.length}<div class="row" style="gap:8px">{#if show === 'Archive' && !picked}<button type="button" class="f with" onclick={() => (going = may)}><Icon name="trash" size={18} />Empty the archive</button>{/if}<button type="button" class="f" onclick={() => (picked = picked ? null : [])}>{picked ? 'Cancel' : 'Select'}</button></div>{/if}{/snippet}
<section class="sec" style="gap:18px">
  {#if me.owner}<div class="head" style="flex-wrap:wrap"><div class="tabs" role="group" aria-label="Whose requests">{#each ['Everyone', 'Mine'] as const as w}<button type="button" class="f" aria-pressed={whose === w} onclick={() => { asks.whose = w; picked = null }}>{w}</button>{/each}</div>{@render tools()}</div>{/if}
  <div class="head" style="flex-wrap:wrap"><div class="tabs slide" role="group" aria-label="Show requests">{#each groups as g}<button type="button" class="f" aria-pressed={show === g} onclick={() => pick(g)}>{label(g)} <span class="count">{count(g)}</span></button>{/each}</div>
    {#if !me.owner}{@render tools()}{/if}</div>
  {#if !list.length}<p class="empty">{none[show]}</p>{/if}
  <ol class="cards">{#each list.slice(0, most) as r (r.id)}{@const getting = f?.now?.request === r.id ? 1 : 0}<li class="panel" class:picked={picked?.includes(r.id)}>{#if picked}{#if canDelete(r, me.owner)}<input type="checkbox" class="ed-tick" checked={picked.includes(r.id)} aria-label="Select {r.name}" onchange={() => mark(r.id)}>{:else}<span class="ed-gap" title="Its songs are on their way"></span>{/if}{/if}<a class="art" href="/requests?open={r.id}" aria-label="Open {r.name}">{#if r.picture && r.covers.length < 4}<Cover from={r.picture} size={88} r={10} />{:else}<Mosaic covers={r.covers} size={88} r={10} />{/if}</a>
      <div class="grow" style="gap:8px"><div><h2><a href="/requests?open={r.id}">{r.name}</a></h2><p class="small soft by"><Who name={r.by} /><span><span style="color:#fff;font-weight:500">{r.by === me.user?.name ? 'You' : r.by}</span> asked {when(r.created)} · {r.source} · {many(r.total, 'song')}</span></p>{#if isTracked(r) || r.wanted}<p style="margin-top:8px"><Tracked {r} /></p>{/if}</div>
        {#if r.note}<p class="small" style="overflow-wrap:anywhere">“{r.note}”</p>{/if}
        {#if r.state === 'approved' || r.state === 'ready'}<div style="max-width:560px"><Stages {r} now={getting ? (f!.now!.percent || 0) / 100 : 0} /></div>{/if}
        <p class="small" style="color:#ddd">{r.state === 'asked' && !me.owner ? 'Waiting for the owner · ' : ''}{line(r, still, getting)}{#if needs(r, me.owner)}<span class="warn">{' · '}{needs(r, me.owner)}</span>{/if}</p>{#if show === 'Tracked' && isTracked(r)}<p class="small soft">{tracking(r, me.owner)}</p>{#if r.trouble}<p class="small warn">{r.trouble}</p>{/if}{/if}</div>
      {#if !picked}<div class="acts">{#if me.owner && (r.state === 'asked' || r.new)}<button type="button" class="f solid" onclick={() => (looking = r)}>Look and approve</button><button type="button" class="f" onclick={() => (rejecting = r)}>{r.state === 'asked' ? 'Reject' : 'No thanks'}</button>{/if}
        <button type="button" class="f" class:solid={!me.owner || r.state !== 'asked' && !r.new && !r.archived || r.wanted && r.state !== 'asked'} onclick={() => open(r)}>Open</button>
        {#if r.by === me.user?.name && r.playlist !== '0' && r.here}<a class="f with" href="/playlist/{r.playlist}"><Icon name="play" size={18} />Playlist</a>{/if}
        {#if show === 'Tracked' && isTracked(r)}<button type="button" class="f" onclick={() => act(() => post(`/requests/${r.id}/follow`, { mode: '' }), `“${r.name}” is not tracked any more`)}>Stop tracking</button>{/if}
        {#if r.archived}<button type="button" class="f" onclick={() => act(() => post(`/requests/${r.id}/restore`), 'Brought back')}>Bring back</button>
        {:else if over(r)}{#if r.state === 'declined' && me.owner}<button type="button" class="f" onclick={() => act(() => post(`/requests/${r.id}/reopen`), 'It waits for you again')}>Reopen</button>{/if}<button type="button" class="f" onclick={() => (isTracked(r) ? (away = r) : act(() => post(`/requests/${r.id}/archive`), 'Archived'))}>Archive</button>{/if}
        {#if canDelete(r, me.owner)}{@const say = isCancel([r], me.owner) ? 'Cancel' : 'Delete'}<button type="button" class="i bin" aria-label="{say} {r.name}" title={say} onclick={() => (going = [r])}><Icon name="trash" size={22} /></button>{/if}</div>{/if}</li>{/each}</ol>
  {#if list.length > most}<button type="button" class="f" style="align-self:flex-start" onclick={() => (most += 60)}>Show more</button>{/if}
  {#if picked}<div class="many" role="group" aria-label="Chosen requests"><b role="status">{chosen.length ? `${chosen.length} chosen` : 'Choose what to delete'}</b><button type="button" class="f" onclick={() => (picked = chosen.length === may.length ? [] : may.map((r) => r.id))}>{chosen.length && chosen.length === may.length ? 'Choose none' : 'Choose all'}</button><button type="button" class="f with solid" disabled={!chosen.length} onclick={() => (going = chosen)}><Icon name="trash" size={18} />Delete</button></div>{/if}
</section>
{#if looking}{@const r = looking}<Approve {r} {f} close={() => (looking = null)} done={() => { changed(); load() }} reject={() => (rejecting = r)} />{/if}
{#if rejecting}<Reject r={rejecting} close={() => (rejecting = null)} done={changed} />{/if}
{#if going}<DeleteRequests l={going} close={() => (going = null)} done={() => { picked = null; changed(); load() }} />{/if}
{#if away}<PutAway r={away} close={() => (away = null)} done={changed} />{/if}

<style>
  b { font-weight: 500 }
  .live { display: flex; align-items: center; gap: 20px; flex-wrap: wrap }
  .now { background: #16243a }
  .pale { color: #c9d3e2 }
  .grow { flex: 1 1 300px; min-width: 0; display: flex; flex-direction: column; gap: 6px }
  .names { display: flex; justify-content: space-between; gap: 16px }
  .percent { font-size: 24px; line-height: 32px; font-variant-numeric: tabular-nums; flex: none }
  .mark { width: 52px; height: 52px; border-radius: 50%; background: rgba(255,255,255,.1); display: flex; align-items: center; justify-content: center; flex: none }
  .track { display: block; height: 6px; border-radius: 3px; background: rgba(255,255,255,.18); overflow: hidden; margin-top: 4px }
  .track span { display: block; height: 100%; border-radius: 3px; background: #fff; transition: width .4s }
  .busy { animation: breathe 1.4s ease-in-out infinite alternate }
  @keyframes breathe { from { opacity: .35 } to { opacity: 1 } }
  @media (prefers-reduced-motion: reduce) { .busy { animation: none } }
  .count { opacity: .7; margin-left: 4px }
  .cards { list-style: none; margin: 0; padding: 0; display: flex; flex-direction: column; gap: 14px }
  .cards > li { display: flex; align-items: center; gap: 20px; flex-wrap: wrap }
  h2 { font-size: 20px; line-height: 27px; overflow-wrap: anywhere }
  h2 a { text-decoration: none }
  h2 a:hover { text-decoration: underline }
  .by { display: flex; align-items: center; gap: 8px; margin-top: 4px }
  .warn { color: #f5c56b }
  .acts { display: flex; gap: 8px; flex-wrap: wrap; align-items: center }
  .art { display: flex }
  .with { display: inline-flex; align-items: center; gap: 8px; text-decoration: none }
  .bin { width: 44px; height: 44px; color: #d0d0d0 }
  .bin:hover { color: #fff }
  .picked { background: #2a2a2a; box-shadow: inset 0 0 0 2px #fff }
  .ed-gap { width: 24px; flex: none }
  .many { position: sticky; bottom: 16px; z-index: 5; display: flex; align-items: center; gap: 10px; flex-wrap: wrap; background: #2e2e2e; border: 1px solid rgba(255,255,255,.16); border-radius: 18px; padding: 12px 14px 12px 20px; box-shadow: 0 14px 40px rgba(0,0,0,.6) }
  .many b { flex: 1 1 64px }
  :global(.main:has(> .dock)) .many { bottom: 124px }
  @media (max-width: 760px) {
    .many { bottom: 92px; gap: 8px; padding: 12px }
    :global(.main:has(> .dock)) .many { bottom: 176px }
    .slide { flex-wrap: nowrap; overflow-x: auto; margin: -3px -16px; padding: 3px 16px; scrollbar-width: none; width: calc(100% + 32px); max-width: none }
    .slide > * { flex: none }
    .cards > li { gap: 14px }
    .art { align-self: flex-start }
    .art :global(> *) { width: 64px !important; height: 64px !important }
    .grow { flex-basis: 180px }
  }
</style>
