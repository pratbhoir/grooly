<script lang="ts">
  // Songs that lack something, what each lacks, and what can be done for several at once.
  import { get, many, post, type Lacking } from '../api'
  import { ignore } from '../passing'
  import { notes, over, songMenu, trying } from '../state.svelte'
  import Cover from './Cover.svelte'
  import Icon from './Icon.svelte'

  let { kind = $bindable(''), online, changed }: { kind: string; online: boolean; changed: () => unknown } = $props()
  type V = { songs: Lacking[]; all: number; ignored: number; folders: string[] }
  let v = $state.raw<V | null>(null), shown = $state(25), busy = $state(false), folder = $state(''), hushed = $state(false) // hushed: looking at the ignored ones
  let ticked = $state<Record<string, boolean>>({})
  let asked = 0
  const load = () => { const n = ++asked; return get<V>(`/problems?kind=${kind}&limit=2000&ignored=${hushed ? 1 : 0}&in=${encodeURIComponent(folder)}`).then((x) => { if (n === asked) v = x }).catch((e) => notes.say(e.message)) }
  $effect(() => { kind; folder; hushed; over.edited; ticked = {}; shown = 25; load() })
  const chosen = $derived(v?.songs.filter((s) => ticked[s.id]) ?? [])
  const all = $derived(!!v?.songs.length && chosen.length === v.songs.length)
  const tick = (on: boolean) => (ticked = Object.fromEntries((v?.songs ?? []).map((s) => [s.id, on])))
  const titles: Record<string, string> = { artist: 'unknown artist', year: 'no year', cover: 'no cover', guessed: 'guessed names' }
  const short = (p: string) => p.split(/[\\/]/).filter(Boolean).slice(-2).join(' / ')

  async function find() {
    busy = true
    if (await trying(() => post('/found/ask', { ids: chosen.map((s) => s.id), replace: false }))) {
      notes.say(`Looking up ${many(chosen.length, 'song')}`)
      ticked = {}
      await changed()
    }
    busy = false
  }
  async function drop(l: Lacking[]) {
    busy = true
    if (await ignore(l.map((s) => s.id), kind, l[0].title)) over.edited++
    busy = false
  }
  async function mind(l: Lacking[]) {
    busy = true
    if (await trying(() => post('/problems/mind', { ignored: l.flatMap((s) => s.kinds.map((k) => ({ id: s.id, kind: k }))) }), `${l.length === 1 ? `“${l[0].title}” is` : `${many(l.length, 'song')} are`} listed again`)) {
      if (v && l.length === v.songs.length) hushed = false
      over.edited++
    }
    busy = false
  }
  const whole = () => (over.ask = { title: 'Look up the whole library?', text: 'Every song is looked up again, also those that lack nothing. Skipped songs stay skipped. About one song a second. Nothing is changed until you approve it.', button: 'Look up', run: async () => { await post('/found/all'); await changed() } })
</script>

<section class="panel box" id="problems" aria-labelledby="problems-title">
  <div class="top">
    <h2 id="problems-title">{hushed ? 'Ignored problems' : 'Songs with problems'}</h2>
    {#if kind}<button type="button" class="f chip" onclick={() => (kind = '')} aria-label="Show every kind of problem">{titles[kind]} <Icon name="x" size={16} /></button>{/if}
    <span class="tools">
      {#if v && v.folders.length > 1}<label><span class="hid">Which songs</span><select class="in folder" bind:value={folder}><option value="">Whole library</option>{#each v.folders as f (f)}<option value={f}>{short(f)}</option>{/each}</select></label>{/if}
      {#if hushed}<button type="button" class="f" class:solid={chosen.length > 0} disabled={busy || !chosen.length} onclick={() => mind(chosen)}>Bring back {chosen.length}</button>
      {:else}
      <button type="button" class="f" disabled={!chosen.length} onclick={() => (over.edit = chosen)}><Icon name="edit" size={18} /> Edit {chosen.length}</button>
      <button type="button" class="f" disabled={busy || !chosen.length || !online} onclick={find}><Icon name="search" size={18} /> Find details for {chosen.length}</button>
      <button type="button" class="f" class:solid={chosen.length > 0} disabled={busy || !chosen.length} title={kind ? `Take “${titles[kind]}” off the list for these songs` : 'Take these songs off the list'} onclick={() => drop(chosen)}>Ignore {chosen.length}</button>{/if}
    </span>
  </div>
  {#if !v}<p class="soft" role="status">Loading…</p>
  {:else if !v.songs.length}<p class="soft">{hushed ? 'Nothing is ignored here.' : kind || folder ? 'No song here lacks this.' : 'Everything looks tidy. New songs are tidied as they arrive.'}</p>
  {:else}
    <label class="every"><input type="checkbox" checked={all} indeterminate={!all && chosen.length > 0} onchange={(e) => tick(e.currentTarget.checked)}>{chosen.length ? `${chosen.length.toLocaleString('en')} chosen` : `Choose all ${v.songs.length.toLocaleString('en')}`}</label>
    <ul>
      {#each v.songs.slice(0, shown) as s (s.id)}
        <li>
          <label><input type="checkbox" checked={!!ticked[s.id]} onchange={(e) => (ticked[s.id] = e.currentTarget.checked)}>
            <span class="pic"><Cover id={s.albumId} size={48} /></span>
            <span class="song"><b>{s.title}</b><span class="small soft">{s.artist} · {s.album}</span></span>
            <span class="small why">{s.reasons.join(', ')}</span></label>
          <button type="button" class="i" aria-label="More for {s.title}" aria-haspopup="menu" onclick={(e) => over.open(e, songMenu(s, [hushed ? { icon: 'back', label: 'List it again', line: true, run: () => mind([s]) } : { icon: 'x', label: kind ? `Ignore “${titles[kind]}”` : 'Ignore its problems', line: true, run: () => drop([s]) }]))}><Icon name="more" size={20} /></button>
        </li>
      {/each}
    </ul>
    {#if v.songs.length > shown}<div><button type="button" class="f" onclick={() => (shown += 100)}>Show more ({(v.songs.length - shown).toLocaleString('en')} left)</button></div>{/if}
    {#if (hushed ? v.ignored : v.all) > v.songs.length}<p class="soft small">The first {v.songs.length.toLocaleString('en')} of {(hushed ? v.ignored : v.all).toLocaleString('en')} are listed here.</p>{/if}
  {/if}
  {#if v && (v.ignored || hushed)}<div class="hush"><span class="small soft">{hushed ? 'These do not count as problems.' : `Ignored: ${v.ignored.toLocaleString('en')}`}</span><button type="button" class="f" onclick={() => (hushed = !hushed)}>{hushed ? 'Back to the problems' : 'Show'}</button></div>{/if}
  {#if online && !hushed}<div><button type="button" class="f" onclick={whole}>Look up the whole library</button></div>{/if}
</section>

<style>
  .box { display: flex; flex-direction: column; gap: 10px; min-width: 0 }
  .top { display: flex; align-items: center; gap: 12px; flex-wrap: wrap }
  h2 { font-size: 20px; line-height: 28px }
  .chip { display: inline-flex; align-items: center; gap: 8px }
  .tools { margin-left: auto; display: flex; gap: 10px; flex-wrap: wrap }
  .tools button { display: inline-flex; align-items: center; gap: 8px }
  .folder { height: 44px; max-width: 280px }
  ul { list-style: none; margin: 0; padding: 0 }
  li { display: flex; align-items: center; gap: 8px; border-top: 1px solid rgba(255,255,255,.12) }
  li label { flex: 1; min-width: 0; display: grid; grid-template-columns: 20px 48px minmax(0, 1fr) minmax(0, 320px); gap: 14px; align-items: center; padding: 10px 0; cursor: pointer }
  input { width: 20px; height: 20px; accent-color: #fff; flex: none; margin: 0 }
  .song b, .song span { display: block; overflow-wrap: anywhere }
  b { font-weight: 500; font-size: 15px; line-height: 20px }
  .why { color: #ffd59a }
  .i { width: 44px; height: 44px }
  .hush { display: flex; align-items: center; gap: 14px; border-top: 1px solid rgba(255,255,255,.12); padding-top: 10px }
  .every { display: flex; gap: 14px; align-items: center; min-height: 44px; font-size: 14px; cursor: pointer }
  @media (max-width: 760px) {
    .tools { margin-left: 0; width: 100% }
    li label { grid-template-columns: 20px 48px minmax(0, 1fr); row-gap: 2px }
    .why { grid-column: 3 }
  }
</style>
