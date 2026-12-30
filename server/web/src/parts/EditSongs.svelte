<script lang="ts">
  // Changing the details of one song, or of several at once. Only what is changed is saved.
  import { get, many, post, type Details, type Song } from '../api'
  import { notes, over, renamed, router, undo } from '../state.svelte'

  const songs = over.edit!, one = songs.length === 1
  const rows = [...(one ? [['title', 'Title', 'w6']] : []), ['artist', 'Artists', 'w6'], ['album', 'Album', one ? 'w4' : 'w6'], ...(one ? [['year', 'Year', 'w2']] : []), ['albumArtist', 'Album artist', one ? 'w4' : 'w6'],
    ...(one ? [['no', 'Track', 'w1'], ['disc', 'Disc', 'w1']] : [['year', 'Year', 'w3']]), ['genre', 'Genre', 'w3'], ['lang', 'Language', one ? 'w3' : 'w6']] as [string, string, string][]

  let now = $state<Record<string, string>>({}), was: Record<string, string> = {}
  let mixed = $state<Record<string, boolean>>({}), ready = $state(false), error = $state(''), busy = $state(false), numbers = $state(false)

  async function load() {
    error = ''
    try {
      if (one) {
        const d = await get<Details>(`/songs/${songs[0].id}/details`)
        for (const [k] of rows) was[k] = d.fields[k].value
      } else {
        // What all the songs share is shown; the rest says that it differs.
        const have: Record<string, string[]> = { artist: songs.map((s) => s.artist), album: songs.map((s) => s.album), year: songs.map((s) => String(s.year || '')), genre: songs.map((s) => s.genre), lang: songs.map((s) => s.lang) }
        const first = await get<Details>(`/songs/${songs[0].id}/details`)
        for (const [k] of rows) {
          const same = !have[k] || new Set(have[k]).size === 1
          was[k] = same ? first.fields[k].value : ''
          mixed[k] = !same
        }
      }
      now = { ...was }
      ready = true
    } catch (e) { error = (e as Error).message }
  }
  load()

  const set = $derived(Object.fromEntries(rows.map(([k]) => [k, (now[k] ?? '').trim()]).filter(([k, v]) => ready && v !== was[k])))
  const changes = $derived(Object.keys(set).length + (numbers ? 1 : 0))

  async function save(e: SubmitEvent) {
    e.preventDefault()
    if (!changes) return
    busy = true
    error = ''
    try {
      const c = await post<{ id: string; songs: number }>('/details', { ids: songs.map((s) => s.id), set, numbers })
      over.edit = null
      await renamed()
      // An album whose name changed may now be another one: follow the songs there.
      if (router.parts[0] === 'album' && ('album' in set || 'albumArtist' in set)) {
        const [s] = await post<Song[]>('/songs/these', { ids: [songs[0].id] })
        if (s && s.albumId !== router.parts[1]) router.go('/album/' + s.albumId, true)
      }
      if (c.id !== '0') notes.say(`Changed ${many(c.songs, 'song')}`, { label: 'Undo', run: () => undo(c.id) })
    } catch (x) { error = (x as Error).message } finally { busy = false }
  }
  const shown = (el: HTMLDialogElement) => { el.showModal() }
</script>

<dialog use:shown onclose={() => (over.edit = null)} aria-label={one ? 'Edit song' : `Edit ${songs.length} songs`}>
  <form onsubmit={save}>
    <h2>{one ? 'Edit song' : `Edit ${many(songs.length, 'song')}`}</h2>
    {#if !one}<p class="small soft">Only the fields you change are saved. The rest stay as they are.</p>{/if}
    {#if !ready && !error}<p class="soft" role="status">Reading…</p>
    {:else if ready}
      <div class="grid">
        {#each rows as [k, label, w]}
          <label class={w}>{label}<input class="in" bind:value={now[k]} inputmode={k === 'year' || k === 'no' || k === 'disc' ? 'numeric' : 'text'} placeholder={mixed[k] ? 'Differs between songs' : ''} autocomplete="off" maxlength="300">
            {#if k === 'artist'}<span class="small soft" style="font-weight:400">Separate several artists with a semicolon</span>{/if}</label>
        {/each}
      </div>
      {#if !one}<label class="tick"><input type="checkbox" bind:checked={numbers}>Number the tracks from their file names</label>{/if}
      {#if !one && 'album' in set}<p class="warn small">These songs move to the album “{set.album}”. Favourites and playlists keep them.</p>{/if}
      <p class="small soft">What you save here stays, also after a rescan. Your music files are not changed.</p>
    {/if}
    {#if error}<p class="err" role="alert">{error}</p>{/if}
    <div class="row" style="justify-content:flex-end;gap:10px">
      {#if !ready && error}<button type="button" class="p" onclick={load}>Try again</button>{/if}
      <button type="button" class="p" onclick={() => (over.edit = null)}>Cancel</button>
      <button class="p solid" disabled={busy || !changes}>{one ? 'Save' : `Save ${songs.length} songs`}</button>
    </div>
  </form>
</dialog>

<style>
  dialog { border: 1px solid rgba(255,255,255,.12); background: #1d1d1d; color: #fff; font-family: Roboto, system-ui, sans-serif; padding: 24px; border-radius: 22px; width: min(560px, calc(100vw - 32px)) }
  dialog::backdrop { background: rgba(0,0,0,.65) }
  form { display: flex; flex-direction: column; gap: 16px }
  label { display: flex; flex-direction: column; gap: 8px; font-size: 15px; font-weight: 500 }
  .grid { display: grid; grid-template-columns: repeat(6, minmax(0, 1fr)); gap: 14px }
  label { min-width: 0 }
  .w1 { grid-column: span 1 } .w2 { grid-column: span 2 } .w3 { grid-column: span 3 } .w4 { grid-column: span 4 } .w6 { grid-column: span 6 }
  .warn { background: #3a3020; border-radius: 12px; padding: 12px 14px }
  @media (max-width: 560px) { .w2, .w3, .w4 { grid-column: span 6 } .w1 { grid-column: span 3 } }
  .tick { display: flex; flex-direction: row !important; gap: 12px; align-items: center; min-height: 44px; cursor: pointer }
  .tick input { width: 20px; height: 20px; accent-color: #fff; margin: 0; flex: none }
</style>
