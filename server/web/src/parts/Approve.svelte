<script lang="ts">
  // The owner looks at a request, takes songs out if they like, and lets it go ahead.
  import { clock, get, many, post, type Detail, type Fetching, type Request } from '../api'
  import { notes } from '../state.svelte'
  import { formats, when, type Mode } from '../requests'
  import Icon from './Icon.svelte'
  import Sheet from './Sheet.svelte'
  import TrackHow from './TrackHow.svelte'
  let { r, f, close, done, reject }: { r: Request; f: Fetching | null; close: () => void; done: () => void; reject: () => void } = $props()
  let d = $state.raw<Detail | null>(null), off = $state<Record<string, boolean>>({}), error = $state(''), busy = $state(false), track = $state<Mode>('ask')
  // svelte-ignore state_referenced_locally
  get<Detail>('/requests/' + r.id).then((x) => (d = x)).catch((e) => (error = e.message))
  const later = $derived(d?.request.state !== 'asked') // songs that were added to the playlist since
  const asks = $derived(!later && !!d?.request.wanted)
  const open = (p: Detail['songs'][number]) => (later ? p.state === 'asked' : !p.song)
  const shown = $derived(d?.songs.filter((p) => !later || open(p)) ?? []), want = $derived(shown.filter(open)), on = $derived(want.filter((p) => !off[p.id]))
  const all = () => { const none = on.length > 0; off = Object.fromEntries(want.map((p) => [p.id, none])) }
  async function go() {
    busy = true
    error = ''
    try { await post(`/requests/${r.id}/approve`, { leave: want.filter((p) => off[p.id]).map((p) => p.id), ...(asks ? { track } : {}) }); notes.say('Approved'); done(); close() } catch (e) { error = (e as Error).message }
    busy = false
  }
</script>

<Sheet title={r.name} sub={`${r.by} asked ${when(r.created)} · ${r.source}`} wide {close}>
  {#if r.note && !later}<p style="line-height:24px;overflow-wrap:anywhere">“{r.note}”</p>{/if}
  {#if d}
    <div class="row" style="justify-content:space-between"><b>{want.length ? `${on.length} of ${many(want.length, 'new song')} chosen` : 'Everything is already here'}</b>{#if want.length > 1}<button type="button" class="f" onclick={all}>{on.length ? 'Choose none' : 'Choose all'}</button>{/if}</div>
    <ol class="list songs" class:short={asks}>{#each shown as p (p.id)}<li><label class="r">{#if open(p)}<input type="checkbox" checked={!off[p.id]} onchange={(e) => (off[p.id] = !e.currentTarget.checked)}>{:else}<span style="width:22px;display:flex"><Icon name="check" size={22} /></span>{/if}<span style="flex:1;min-width:0"><span class="cut t">{p.title}</span><span class="cut small soft" style="display:block">{p.artist || 'Artist not known'}</span></span><span class="num">{open(p) ? (p.ms ? clock(p.ms) : '') : 'Already here'}</span></label></li>{/each}</ol>
    {#if want.length}<p class="small soft">{f?.on ? `Goes to ${d.folder} as ${formats[f.format]}.` : 'Downloads are off, so each song waits for a file from you.'} {r.by} sees songs you leave out as “Not added”.</p>{/if}
    {#if asks}<section class="track"><div><b>{r.by} also wants this playlist tracked</b><p class="small soft">Grooly then looks for songs that are added to it later. You can change this at any time.</p></div><TrackHow value={track} set={(m) => (track = m)} {busy} /></section>{/if}
  {:else if !error}<p class="soft" role="status">Reading…</p>{/if}
  {#if error}<p class="err" role="alert">{error}</p>{/if}
  <div class="row" style="gap:10px"><button type="button" class="p solid" disabled={busy || !d} onclick={go}><Icon name="check" size={22} />{on.length ? `Approve ${many(on.length, 'song')}` : 'Approve without new songs'}</button><button type="button" class="p" disabled={busy} onclick={() => { close(); reject() }}>{later ? 'No thanks' : 'Reject the request'}</button></div>
</Sheet>

<style>
  .songs { max-height: 38vh; overflow: auto; flex: none; margin: 0 -10px }
  .short { max-height: 30vh }
  .songs label { cursor: pointer; min-height: 56px }
  .track { display: flex; flex-direction: column; gap: 14px; border-top: 1px solid rgba(255,255,255,.14); padding-top: 18px }
  .t { display: block; font-size: 15px; line-height: 21px; font-weight: 500 }
  input { width: 22px; height: 22px; accent-color: #fff; margin: 0; flex: none }
</style>
