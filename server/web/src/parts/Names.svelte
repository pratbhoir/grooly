<script lang="ts">
  // Tidying song names: what would change in a library that was already here, and what was changed.
  import { day, get, many, post, type Change } from '../api'
  import { notes, over, player, renamed, trying, undo } from '../state.svelte'
  import type { Snippet } from 'svelte'
  import Switch from './Switch.svelte'
  let { children }: { children?: Snippet } = $props() // stands above the history, which can grow long

  type Proposal = { id: string; path: string; changes: { field: string; was: string; now: string }[]; kinds: string[]; unsure: boolean }
  type V = { state: 'on' | 'off' | 'ask'; changes: Proposal[]; history: Change[]; scanning: boolean }
  let v = $state.raw<V | null>(null), error = $state(''), busy = $state(false), show = $state('all'), shown = $state(50)
  let ticked = $state<Record<string, boolean>>({}) // only those a person has set
  const load = () => get<V>('/names').then((x) => { v = x; error = '' }).catch((e) => (error = e.message))
  $effect(() => { over.edited; load() })
  // While music is being read the list is not complete yet.
  $effect(() => { if (!v?.scanning) return; const t = setTimeout(load, 3000); return () => clearTimeout(t) })

  const names: Record<string, string> = { title: 'Title', artist: 'Artists', album: 'Album', albumArtist: 'Album artist' }
  const kinds = [['website', 'Website names'], ['number', 'Track numbers'], ['quality', 'Quality labels'], ['remark', 'Other remarks']] as const
  const on = (p: Proposal) => ticked[p.id] ?? !p.unsure
  const count = $derived(v?.changes.filter(on).length ?? 0)
  const tabs = $derived([['all', 'All', v?.changes.length ?? 0], ...kinds.map(([k, t]) => [k, t, v?.changes.filter((p) => p.kinds.includes(k)).length ?? 0]), ['unsure', 'Not sure', v?.changes.filter((p) => p.unsure).length ?? 0]].filter((x) => x[0] === 'all' || x[2]) as [string, string, number][])
  const list = $derived(v?.changes.filter((p) => show === 'all' || (show === 'unsure' ? p.unsure : p.kinds.includes(show))) ?? [])
  const file = (path: string) => path.split(/[\\/]/).slice(-2).join('/')

  async function set(to: boolean, skip: string[] = []) {
    busy = true
    const r = await trying(() => post<{ change: Change }>('/names', { on: to, skip }))
    if (r) {
      ticked = {}
      await renamed()
      await load()
      if (r.change.id !== '0') notes.say(`Tidied ${many(r.change.songs, 'song')}`, { label: 'Undo', run: () => undo(r.change.id) })
      else notes.say(to ? 'Names are tidied from now on' : 'Names are shown as the files have them')
    }
    busy = false
  }
  const off = () => (over.ask = { title: 'Stop tidying names?', text: 'Every song shows its name as the file has it again. What you changed yourself stays.', button: 'Stop tidying', run: () => set(false) })
  async function take(c: Change) {
    busy = true
    await undo(c.id)
    await load()
    busy = false
  }
  const which = (c: Change) => (c.songs === 1 ? c.label : c.label ? `songs in ${c.label}` : many(c.songs, 'song'))
  const what = (c: Change) => (c.kind === 'tidy' ? 'Tidied names' : c.kind === 'found' ? `Found details for ${which(c)}` : c.kind === 'reset' ? `Back to the file’s details: ${which(c)}` : `You edited ${which(c)}`)
  const when = (at: number) => day(at, { day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit' })
</script>

{#if error}<div class="empty"><p class="err" role="alert">{error}</p><button type="button" class="f" onclick={load}>Try again</button></div>
{:else if !v}<p class="soft" role="status">Looking through your songs…</p>
{:else}
  {#if v.state === 'on'}
    <section class="sec"><h2>Tidy names</h2>
      <div><Switch title="Take junk out of song names" sub="Website names, quality labels and track numbers are left out as music is read. Your files are not changed." on={true} set={off} /></div>
      <p class="soft">To correct a single song, choose “Edit details” from its menu. For an album, use the album’s menu.</p></section>
  {:else}
    <section class="sec"><h2>{v.changes.length ? `${many(v.changes.length, 'song')} can be tidied` : v.state === 'off' ? 'Tidying names is off' : 'Your song names look tidy'}</h2>
      <p class="soft">{v.changes.length ? 'Look through the changes. A song you leave unticked keeps its name as it is, also later. Your music files are not changed, and you can undo this.' : 'Grooly can take website names, quality labels and track numbers out of new music as it is read.'}</p>
      {#if v.scanning}<p class="soft" role="status">Grooly is still reading your music. This list grows until it has finished.</p>{/if}
      {#if v.changes.length}
        <div class="tabs" role="group" aria-label="Kind of change">{#each tabs as [k, t, n]}<button type="button" class="f" aria-pressed={show === k} onclick={() => { show = k; shown = 50 }}>{t} {n}</button>{/each}</div>
        <ul class="panel">
          {#each list.slice(0, shown) as p (p.id)}
            <li><label>
              <input type="checkbox" checked={on(p)} onchange={(e) => (ticked[p.id] = e.currentTarget.checked)}>
              <span class="what">
                {#each p.changes as c}<span class="line"><span class="small soft field">{names[c.field]}</span><span class="was"><s>{c.was}</s></span><span aria-hidden="true" class="soft">→</span><span class="hid">becomes</span><span class="now">{c.now}</span></span>{/each}
                <span class="small soft path">{file(p.path)}{#if p.unsure}{' · '}<b>Not sure: this may be part of the name</b>{/if}</span>
              </span>
            </label></li>
          {/each}
        </ul>
        {#if list.length > shown}<div><button type="button" class="p" style="padding:0 22px" onclick={() => (shown += 200)}>Show more ({list.length - shown} left)</button></div>{/if}
      {/if}
      <div class="row go" class:over={!!player.song}><span class="soft small">{#if v.changes.length}{count} of {v.changes.length} ticked{/if}</span>
        {#if v.state === 'ask'}<button type="button" class="p" style="margin-left:auto;padding:0 22px" disabled={busy || v.scanning} onclick={() => set(false)}>Not now</button>{/if}
        <button type="button" class="p solid" style="padding:0 22px" disabled={busy || v.scanning || (!!v.changes.length && !count)} onclick={() => set(true, v!.changes.filter((p) => !on(p)).map((p) => p.id))}>{busy ? 'Working…' : v.changes.length ? `Tidy ${many(count, 'song')}` : 'Turn on tidying'}</button></div>
    </section>
  {/if}
  {@render children?.()}
  {#if v.history.length}
    <section class="sec"><h2>Changes</h2><p class="soft">Undo puts back what a change did. Anything you changed again afterwards stays.</p>
      <div>{#each v.history as c (c.id)}<div class="set"><span style="flex:1;min-width:0"><b class="cut">{what(c)}</b><span class="small soft" style="display:block">{when(c.at)} · {many(c.songs, 'song')}</span></span><button type="button" class="f" disabled={busy} onclick={() => take(c)} aria-label="Undo: {what(c)}">Undo</button></div>{/each}</div></section>
  {/if}
{/if}

<style>
  b { font-weight: 500 }
  .set b { display: block; font-size: 16px; line-height: 22px }
  ul { list-style: none; margin: 0; padding: 4px 20px }
  li + li { border-top: 1px solid rgba(255,255,255,.12) }
  label { display: flex; gap: 14px; align-items: flex-start; padding: 12px 0; cursor: pointer }
  input { width: 20px; height: 20px; accent-color: #fff; flex: none; margin: 2px 0 0 }
  .what { display: flex; flex-direction: column; gap: 6px; min-width: 0; flex: 1 }
  .line { display: grid; grid-template-columns: 96px minmax(0, 1fr) auto minmax(0, 1fr); gap: 10px; align-items: baseline; overflow-wrap: anywhere }
  .was { color: #b3b3b3 }
  .now { color: #8fe3a5; font-weight: 500 }
  .path { overflow-wrap: anywhere }
  input:not(:checked) + .what .now { color: #b3b3b3; font-weight: 400 }
  input:not(:checked) + .what s { text-decoration: none }
  .go { justify-content: space-between; position: sticky; bottom: 0; background: #000; padding: 10px 0; z-index: 2 }
  @media (max-width: 760px) { ul { padding: 4px 14px } .line { grid-template-columns: minmax(0, 1fr); gap: 2px } .line > [aria-hidden] { display: none } .go { bottom: 76px } .go.over { bottom: 172px } }
  @media (min-width: 761px) { .go.over { bottom: 112px } }
</style>
