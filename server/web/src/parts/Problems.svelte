<script lang="ts">
  // Songs that lack something, what each lacks, and what can be done for several at once.
  import { get, many, post, type Lacking } from '../api'
  import { notes, over, trying } from '../state.svelte'
  import Cover from './Cover.svelte'

  let { kind = $bindable(''), online, changed }: { kind: string; online: boolean; changed: () => unknown } = $props()
  let v = $state.raw<{ songs: Lacking[]; all: number } | null>(null), shown = $state(25), busy = $state(false)
  let ticked = $state<Record<string, boolean>>({})
  let asked = 0
  const load = () => { const n = ++asked; return get<typeof v>(`/problems?kind=${kind}&limit=2000`).then((x) => { if (n === asked) v = x }).catch((e) => notes.say(e.message)) }
  $effect(() => { kind; over.edited; ticked = {}; shown = 25; load() })
  const chosen = $derived(v?.songs.filter((s) => ticked[s.id]) ?? [])
  const all = $derived(!!v?.songs.length && chosen.length === v.songs.length)
  const tick = (on: boolean) => (ticked = Object.fromEntries((v?.songs ?? []).map((s) => [s.id, on])))

  async function find() {
    busy = true
    if (await trying(() => post('/found/ask', { ids: chosen.map((s) => s.id), replace: false }))) {
      notes.say(`Looking up ${many(chosen.length, 'song')}`)
      ticked = {}
      await changed()
    }
    busy = false
  }
  const whole = () => (over.ask = { title: 'Look up the whole library?', text: 'Every song is looked up again, also those that lack nothing. About one song a second. Nothing is changed until you approve it.', button: 'Look up', run: async () => { await post('/found/all'); await changed() } })
  const kinds = [['', 'All'], ['artist', 'No artist'], ['year', 'No year'], ['cover', 'No cover'], ['guessed', 'Guessed names']]
</script>

<section class="sec" id="problems"><h2>Songs with problems</h2>
  <div class="tabs" role="group" aria-label="What is lacking">{#each kinds as [k, t]}<button type="button" class="f" aria-pressed={kind === k} onclick={() => (kind = k)}>{t}</button>{/each}</div>
  {#if !v}<p class="soft" role="status">Loading…</p>
  {:else if !v.songs.length}<p class="soft">{kind ? 'No song lacks this.' : 'Everything looks tidy. New songs are tidied as they arrive.'}</p>
  {:else}
    <div class="row" style="gap:10px">
      <label class="every"><input type="checkbox" checked={all} onchange={(e) => tick(e.currentTarget.checked)}>{chosen.length ? `${chosen.length.toLocaleString('en')} chosen` : `All ${v.songs.length.toLocaleString('en')}`}</label>
      <button type="button" class="f solid" disabled={busy || !chosen.length || !online} onclick={find}>Find details for {chosen.length}</button>
      <button type="button" class="f" disabled={!chosen.length} onclick={() => (over.edit = chosen)}>Edit {chosen.length}</button>
    </div>
    <ul class="panel">
      {#each v.songs.slice(0, shown) as s (s.id)}
        <li><label><input type="checkbox" checked={!!ticked[s.id]} onchange={(e) => (ticked[s.id] = e.currentTarget.checked)}>
          <span class="pic"><Cover id={s.albumId} size={48} /></span>
          <span style="min-width:0"><b>{s.title}</b><span class="small soft">{s.artist} · {s.album}</span><span class="small why">{s.reasons.join(' · ')}</span></span></label></li>
      {/each}
    </ul>
    {#if v.songs.length > shown}<div><button type="button" class="p" style="padding:0 22px" onclick={() => (shown += 100)}>Show more ({v.songs.length - shown} left)</button></div>{/if}
    {#if v.all > v.songs.length}<p class="soft small">The first {v.songs.length.toLocaleString('en')} of {v.all.toLocaleString('en')} are listed here.</p>{/if}
  {/if}
  {#if online}<div><button type="button" class="f" onclick={whole}>Look up the whole library</button></div>
  {:else}<p class="soft small">To find details, switch on finding them online, above.</p>{/if}
</section>

<style>
  ul { list-style: none; margin: 0; padding: 4px 16px }
  li + li { border-top: 1px solid rgba(255,255,255,.12) }
  li label { display: flex; gap: 14px; align-items: center; padding: 10px 0; cursor: pointer }
  input { width: 20px; height: 20px; accent-color: #fff; flex: none; margin: 0 }
  .pic { width: 48px; flex: none }
  b, li span span { display: block; overflow-wrap: anywhere }
  b { font-weight: 500; font-size: 15px; line-height: 20px }
  .why { color: #ffd59a }
  .every { display: flex; gap: 10px; align-items: center; min-height: 44px; font-size: 14px; cursor: pointer }
</style>
