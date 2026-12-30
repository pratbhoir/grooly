<script lang="ts">
  // Several songs from one folder, matched to one album and applied together.
  import { many, post, type Change, type Review, type Song } from '../api'
  import { common, type Group } from '../albums'
  import { keys } from '../keys'
  import { notes, over, renamed, trying, undo } from '../state.svelte'
  import Cover from './Cover.svelte'
  import Listen from './Listen.svelte'
  import Match from './Match.svelte'
  let { v, changed, covers = false }: { v: Group; changed: (next?: Review) => unknown; covers?: boolean } = $props()

  const names: Record<string, string> = { album: 'Album', albumArtist: 'Album artist', year: 'Year', genre: 'Genre' }
  let chosen = $state(''), at = $state(0), every = $state(false), busy = $state(false)
  let ticked = $state<Record<string, boolean>>({})
  let listen = $state<ReturnType<typeof Listen>>()
  const o = $derived(v.options.find((x) => x.key === chosen) ?? v.options[0])
  const covered = $derived(v.songs.filter((s) => s.id in o.picks))
  const song = $derived(covered[Math.min(at, covered.length - 1)])
  const rows = $derived(['album', 'albumArtist', 'year', 'genre'].map((f) => common(covered, o, f)).filter((x) => x !== null))
  const on = (r: (typeof rows)[number]) => ticked[r.field] ?? (r.missing && r.field !== 'albumArtist')
  const rest = $derived(v.songs.length - covered.length)
  const year = (key: string) => { const x = v.options.find((y) => y.key === key)!; return common(v.songs, x, 'year')?.to ?? '' }

  // Each song gets its own suggestion: the ticked album details, and its own empty name and singer.
  const takes = $derived(covered.map((s) => ({ id: s.id, pick: o.picks[s.id],
    fields: s.found[o.picks[s.id]].changes.filter((d) => (d.field === 'title' || d.field === 'artist' ? d.missing : rows.some((r) => r.field === d.field && on(r)))).map((d) => d.field) })))
  const any = $derived(takes.some((t) => t.fields.length))

  async function apply() {
    if (busy || !any) return
    busy = true
    const r = await trying(() => post<Change>('/found/take', { takes }))
    if (r) {
      await renamed()
      if (r.id !== '0') notes.say(`Changed ${many(r.songs, 'song')}`, { label: 'Undo', run: () => undo(r.id) })
      await changed()
    }
    busy = false
  }
  async function pass(never: boolean) {
    busy = true
    if (await trying(() => post('/found/pass', { ids: covered.map((s) => s.id), never }))) await changed()
    busy = false
  }
  async function byHand() {
    const l = await trying(() => post<Song[]>('/songs/these', { ids: covered.map((s) => s.id) }))
    if (l?.length) over.edit = l
  }
</script>

<!-- svelte-ignore a11y_no_noninteractive_tabindex, a11y_no_noninteractive_element_interactions -->
<article class="panel" tabindex="0" aria-label="{v.songs[0].album}, {covered.length} songs" onkeydown={(e) => keys(e, { play: () => listen?.toggle(), apply, skip: () => pass(false) })}>
  <div class="who">
    <div class="pic"><Cover id={v.id} size={56} /></div>
    <div style="min-width:0"><b>{v.songs[0].album}</b><span class="small soft">{many(covered.length, 'song')} matched together</span></div>
  </div>

  <div class="row" style="justify-content:space-between;gap:10px">
    <span class="small soft cut" style="min-width:0">Listening to {song.title}: song {Math.min(at, covered.length - 1) + 1} of {covered.length}</span>
    <span class="row" style="gap:8px"><button type="button" class="f" disabled={at <= 0} onclick={() => at--}>Previous</button><button type="button" class="f" disabled={at >= covered.length - 1} onclick={() => at++}>Next song</button></span>
  </div>
  {#key song.id}<Listen bind:this={listen} id={song.id} ms={song.ms} pick={o.picks[song.id]} />{/key}

  {#if v.options.length > 1}
    <p class="small soft">More than one album has these songs. Pick one.</p>
    <div class="row" style="gap:8px" role="group" aria-label="Album">
      {#each v.options.slice(0, 4) as x (x.key)}<button type="button" class="f" aria-pressed={o.key === x.key} onclick={() => { chosen = x.key; ticked = {}; at = 0 }}>{x.album}{year(x.key) ? ' · ' + year(x.key) : ''}{x.kind === 'compilation' ? ' · compilation' : ''}</button>{/each}
    </div>
  {/if}
  {#if covers && song.found[o.picks[song.id]].group}{#key o.key}<img class="art" alt="Suggested cover" src="/api/v1/found/{song.id}/cover?pick={o.picks[song.id]}" onload={(e) => (e.currentTarget as HTMLElement).classList.add('here')} onerror={(e) => (e.currentTarget as HTMLElement).remove()}>{/key}{/if}

  {#if rows.length}
    <ul>
      {#each rows as r (r.field)}
        <li><label>
          <input type="checkbox" checked={on(r)} onchange={(e) => (ticked[r.field] = e.currentTarget.checked)}>
          <span class="line"><span class="small soft">{names[r.field]}</span><span class="was">{r.now || 'Not set'}{#if r.yours}<span class="small"> (you typed this)</span>{/if}</span><span aria-hidden="true" class="soft">→</span><span class="hid">becomes</span><span class="new">{r.to}{#if r.differs}<span class="small soft"> (some songs differ)</span>{/if}</span></span>
        </label></li>
      {/each}
    </ul>
  {/if}
  <p class="small soft">Titles and singers are filled where a song has none. See all the songs to check them.{#if rest} {many(rest, 'other song')} of this folder {rest === 1 ? 'has' : 'have'} no match for this album and {rest === 1 ? 'stays' : 'stay'} in the list.{/if}</p>

  <div class="row" style="gap:10px">
    <button type="button" class="f solid" disabled={busy || !any} onclick={apply}>Apply to {many(covered.length, 'song')}</button>
    <button type="button" class="f" aria-expanded={every} onclick={() => (every = !every)}>{every ? 'Hide the songs' : `See all ${covered.length} songs`}</button>
    <button type="button" class="f" disabled={busy} onclick={byHand}>Edit by hand</button>
    <button type="button" class="f" disabled={busy} onclick={() => pass(false)}>Skip</button>
    <button type="button" class="f" disabled={busy} onclick={() => pass(true)}>Never suggest this</button>
  </div>
  {#if every}<div class="each">{#each v.songs as s (s.id)}<Match v={s} {changed} {covers} />{/each}</div>{/if}
</article>

<style>
  article { display: flex; flex-direction: column; gap: 14px; min-width: 0 }
  .who { display: flex; gap: 14px; align-items: center }
  .pic { width: 56px; flex: none }
  .who b, .who span { display: block; overflow-wrap: anywhere }
  b { font-weight: 500; font-size: 16px; line-height: 22px }
  ul { list-style: none; margin: 0; padding: 0 }
  li + li { border-top: 1px solid rgba(255,255,255,.12) }
  li label { display: flex; gap: 12px; align-items: flex-start; padding: 10px 0; cursor: pointer }
  input { width: 20px; height: 20px; accent-color: #fff; flex: none; margin: 1px 0 0 }
  .line { display: grid; grid-template-columns: 96px minmax(0, 1fr) auto minmax(0, 1fr); gap: 10px; align-items: baseline; overflow-wrap: anywhere; flex: 1; min-width: 0 }
  .was { color: #b3b3b3 }
  .new { color: #8fe3a5; font-weight: 500 }
  input:not(:checked) + .line .new { color: #b3b3b3; font-weight: 400 }
  .art { width: 96px; height: 96px; border-radius: 10px; object-fit: cover; display: none }
  .art:global(.here) { display: block }
  .each { display: flex; flex-direction: column; gap: 12px; padding-left: 12px; border-left: 2px solid rgba(255,255,255,.14) }
  @media (max-width: 760px) { .line { grid-template-columns: minmax(0, 1fr); gap: 2px } .line > [aria-hidden] { display: none } .each { padding-left: 8px } }
</style>
