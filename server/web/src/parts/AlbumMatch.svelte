<script lang="ts">
  // Several songs from one folder, matched to one album and applied together.
  import { many, post, type Change, type Review, type Song } from '../api'
  import { common, type Group } from '../albums'
  import { giveCover, hasCover } from '../covers'
  import { keys } from '../keys'
  import { notes, over, renamed, trying, undo } from '../state.svelte'
  import Compare from './Compare.svelte'
  import Cover from './Cover.svelte'
  import Icon from './Icon.svelte'
  import Listen from './Listen.svelte'
  import Match from './Match.svelte'
  import Tag from './Tag.svelte'
  let { v, changed, covers = false, move }: { v: Group; changed: (next?: Review) => unknown; covers?: boolean; move?: (by: number) => void } = $props()

  const names: Record<string, string> = { album: 'Album', albumArtist: 'Album artist', year: 'Year', genre: 'Genre' }
  let chosen = $state(''), at = $state(0), every = $state(false), busy = $state(false)
  let ticked = $state<Record<string, boolean>>({})
  let listen = $state<ReturnType<typeof Listen>>()
  const o = $derived(v.options.find((x) => x.key === chosen) ?? v.options[0])
  // Keep to the album first shown, even when a later answer would rank another above it.
  $effect(() => { if (!chosen && v.options[0]) chosen = v.options[0].key })
  const covered = $derived(v.songs.filter((s) => s.id in o.picks))
  const song = $derived(covered[Math.min(at, covered.length - 1)])
  const fields = $derived(['album', 'albumArtist', 'year', 'genre'].map((f) => common(covered, o, f)).filter((x) => x !== null))
  const on = (r: (typeof fields)[number]) => ticked[r.field] ?? (r.missing && r.field !== 'albumArtist')
  const rest = $derived(v.songs.length - covered.length)
  const year = (key: string) => { const x = v.options.find((y) => y.key === key)!; return common(v.songs, x, 'year')?.to ?? '' }
  const match = $derived(song.found[o.picks[song.id]])

  let has = $state<boolean | null>(null)
  $effect(() => { const id = v.songs[0].id; hasCover(id).then((x) => (has = x)) })
  const album = $derived(fields.find((f) => f.field === 'album'))
  const group = $derived(covered.map((s) => s.found[o.picks[s.id]].group).find(Boolean))
  const withCover = $derived(covers && !!group && has !== null && (!album || on(album)))
  const takeCover = $derived(withCover && (ticked.cover ?? !has))

  // Each song gets its own suggestion: the ticked album details, and its own empty name and singer.
  const takes = $derived(covered.map((s) => ({ id: s.id, pick: o.picks[s.id],
    fields: s.found[o.picks[s.id]].changes.filter((d) => (d.field === 'title' || d.field === 'artist' ? d.missing : fields.some((r) => r.field === d.field && on(r)))).map((d) => d.field) })))
  const any = $derived(takes.some((t) => t.fields.length))
  const rows = $derived([
    ...fields.map((r) => ({ key: r.field, label: names[r.field], now: r.now, to: r.to, on: on(r), note: r.differs ? 'some songs differ' : undefined })),
    ...(withCover ? [{ key: 'cover', label: 'Cover', now: has ? 'from the file (kept)' : 'none', to: 'from Cover Art Archive', on: takeCover, src: `/api/v1/found/${song.id}/cover?pick=${o.picks[song.id]}` }] : []),
  ])

  async function apply() {
    if (busy || (!any && !takeCover)) return
    busy = true
    const first = covered[0].id, from = group!, cover = takeCover, ids = covered.map((s) => s.id)
    const r = any ? await trying(() => post<Change>('/found/take', { takes })) : null
    if (r || !any) {
      if (cover) await giveCover(first, from)
      if (!any) await trying(() => post('/found/pass', { ids, never: false }))
      await renamed()
      if (r && r.id !== '0') notes.say(`Changed ${many(r.songs, 'song')}`, { label: 'Undo', run: () => undo(r.id) })
      else if (cover) notes.say('Cover saved')
      await changed()
    }
    busy = false
  }
  async function pass(never: boolean) {
    busy = true
    if (await trying(() => post('/found/pass', { ids: covered.map((s) => s.id), never }))) await changed()
    busy = false
  }
  async function again() {
    busy = true
    if (await trying(() => post('/found/ask', { ids: covered.map((s) => s.id), replace: true }))) {
      notes.say(`Looking up ${many(covered.length, 'song')} again`)
      await changed()
    }
    busy = false
  }
  async function byHand() {
    const l = await trying(() => post<Song[]>('/songs/these', { ids: covered.map((s) => s.id) }))
    if (l?.length) over.edit = l
  }
</script>

<!-- svelte-ignore a11y_no_noninteractive_tabindex, a11y_no_noninteractive_element_interactions -->
<article class="panel" tabindex="0" aria-label="{v.songs[0].album}, {covered.length} songs" onkeydown={(e) => keys(e, { play: () => listen?.toggle(), apply, skip: () => pass(false), move })}>
  <div class="who">
    <div class="pic"><Cover id={v.id} size="100%" /></div>
    <div style="min-width:0">
      <b class="name">{v.songs[0].album}</b>
      <span class="small soft">{many(covered.length, 'song')} matched together</span>
      <Tag state={v.songs[0].state} />
    </div>
  </div>

  <div class="songs">
    {#key song.id}<Listen bind:this={listen} id={song.id} ms={song.ms} pick={o.picks[song.id]} match={match.ms} label="Listening to {song.title}: song {Math.min(at, covered.length - 1) + 1} of {covered.length}" />{/key}
    <div class="row" style="gap:8px;justify-content:flex-end"><button type="button" class="f" disabled={at <= 0} onclick={() => at--}>Previous song</button><button type="button" class="f" disabled={at >= covered.length - 1} onclick={() => at++}>Next song</button></div>
  </div>

  {#if v.options.length > 1}
    <p class="why small"><Icon name="alert" size={18} />More than one album has these songs. Pick one.</p>
  {/if}
  <div class="row" style="gap:8px" role="group" aria-label="Album">
    {#if v.options.length > 1}{#each v.options.slice(0, 4) as x (x.key)}<button type="button" class="f" aria-pressed={o.key === x.key} onclick={() => { chosen = x.key; ticked = {}; at = 0 }}>{x.album}{year(x.key) ? ' · ' + year(x.key) : ''}{x.kind === 'compilation' ? ' · compilation' : ''}</button>{/each}{/if}
    <button type="button" class="f again" disabled={busy} onclick={again}><Icon name="search" size={18} />Search again</button>
  </div>

  {#if rows.length}<Compare {rows} set={(k, x) => (ticked[k] = x)} />{:else}<p class="soft">The album details already match. Titles and singers that are missing will be filled.</p>{/if}
  <p class="small soft">Title, artists and track number of each song are under “See all {v.songs.length} songs”, each with its own play button.{' '}{#if rest}{many(rest, 'other song')} of this folder {rest === 1 ? 'has' : 'have'} no match for this album and {rest === 1 ? 'stays' : 'stay'} in the list.{/if}</p>

  <div class="actions">
    <div>
      <button type="button" class="f" disabled={busy} onclick={() => pass(false)}>Skip</button>
      <button type="button" class="f" disabled={busy} onclick={() => pass(true)}>Never suggest this</button>
      <button type="button" class="f" disabled={busy} onclick={byHand}>Edit by hand</button>
    </div>
    <div>
      <button type="button" class="f" aria-expanded={every} onclick={() => (every = !every)}>{every ? 'Hide the songs' : `See all ${v.songs.length} songs`}</button>
      <button type="button" class="f solid" disabled={busy || (!any && !takeCover)} onclick={apply}>Apply to {many(covered.length, 'song')}</button>
    </div>
  </div>
  {#if every}<div class="each">{#each v.songs as s (s.id)}<Match v={s} {changed} {covers} />{/each}</div>{/if}
</article>

<style>
  article { display: flex; flex-direction: column; gap: 14px; min-width: 0 }
  .who { display: flex; gap: 14px; align-items: center }
  .pic { width: 96px; flex: none }
  .who b, .who div > span { display: block; overflow-wrap: anywhere }
  .name { font-size: 22px; line-height: 28px; font-weight: 700 }
  .again { display: inline-flex; align-items: center; gap: 8px }
  .songs { display: flex; flex-direction: column; gap: 8px }
  .why { display: flex; gap: 10px; align-items: center; padding: 10px 14px; border-radius: 10px; background: rgba(255,190,80,.13); color: #ffe2b0 }
  .actions { display: flex; flex-wrap: wrap; gap: 10px; justify-content: space-between }
  .actions > div { display: flex; flex-wrap: wrap; gap: 10px }
  .each { display: flex; flex-direction: column; gap: 12px; padding-left: 12px; border-left: 2px solid rgba(255,255,255,.14) }
  @media (max-width: 760px) { .pic { width: 64px } .name { font-size: 18px; line-height: 24px } .each { padding-left: 8px } }
</style>
