<script lang="ts">
  // What was passed over. Nothing is lost: each can go back to the review.
  import { put, type Review } from '../api'
  import { names } from '../choose'
  import { bringBack } from '../passing'
  import { over, trying } from '../state.svelte'
  import Cover from './Cover.svelte'
  let { songs, all, quiet }: { songs: Review[]; all: number; quiet: string[] } = $props()
  let ticked = $state<Record<string, boolean>>({}), shown = $state(50), busy = $state(false)
  const chosen = $derived(songs.filter((s) => ticked[s.id]))
  const label = $derived(names(quiet))
  async function back(l: Review[]) {
    busy = true
    if (await bringBack(l, l[0].title)) { ticked = {}; over.edited++ }
    busy = false
  }
  async function hear(folder: string) {
    busy = true
    if (await trying(() => put('/found/quiet', { folder, on: false }), 'New songs in this folder are looked up again')) over.edited++
    busy = false
  }
</script>

{#if songs.length}
  <div class="top">
    <label class="every"><input type="checkbox" checked={chosen.length === songs.length} indeterminate={chosen.length > 0 && chosen.length < songs.length} onchange={(e) => (ticked = Object.fromEntries(songs.map((s) => [s.id, e.currentTarget.checked])))}>{chosen.length ? `${chosen.length.toLocaleString('en')} chosen` : `Choose all ${songs.length.toLocaleString('en')}`}</label>
    <button type="button" class="f" class:solid={chosen.length > 0} disabled={busy || !chosen.length} onclick={() => back(chosen)}>Bring back {chosen.length}</button>
  </div>
  <ul>
    {#each songs.slice(0, shown) as s (s.id)}
      <li>
        <label><input type="checkbox" checked={!!ticked[s.id]} onchange={(e) => (ticked[s.id] = e.currentTarget.checked)}>
          <span class="pic"><Cover id={s.albumId} size={40} /></span>
          <span class="song"><b>{s.title}</b><span class="small soft">{s.artist} · {s.album}</span></span>
          <span class="small soft why">{s.state === 'never' ? 'Never suggest' : 'Skipped'}</span></label>
        <button type="button" class="f" disabled={busy} aria-label="Bring back {s.title}" onclick={() => back([s])}>Bring back</button>
      </li>
    {/each}
  </ul>
  {#if songs.length > shown}<div><button type="button" class="f" onclick={() => (shown += 100)}>Show more ({(songs.length - shown).toLocaleString('en')} left)</button></div>{/if}
  {#if all > songs.length}<p class="small soft">The first {songs.length.toLocaleString('en')} of {all.toLocaleString('en')} are listed here.</p>{/if}
  <p class="small soft">Skipped songs stay here, also when you look up the whole library.</p>
{:else}<p class="soft none">Nothing is skipped. What you skip is kept here, so you can bring it back.</p>{/if}

{#if quiet.length}
  <h3>Folders that are not looked up</h3>
  <ul>{#each quiet as f (f)}<li><span class="song name" title={f}><b>{label(f)}</b><span class="small soft">New songs here get no suggestions</span></span><button type="button" class="f" disabled={busy} aria-label="Look up {label(f)} again" onclick={() => hear(f)}>Look up again</button></li>{/each}</ul>
{/if}

<style>
  .top { display: flex; align-items: center; justify-content: space-between; gap: 12px; flex-wrap: wrap }
  ul { list-style: none; margin: 0; padding: 0 }
  li { display: flex; align-items: center; gap: 12px; border-top: 1px solid rgba(255,255,255,.12); min-height: 60px }
  li label { flex: 1; min-width: 0; display: grid; grid-template-columns: 20px 40px minmax(0, 1fr) auto; gap: 14px; align-items: center; padding: 8px 0; cursor: pointer }
  input { width: 20px; height: 20px; accent-color: #fff; margin: 0 }
  .song { min-width: 0 }
  .name { flex: 1; padding: 8px 0 }
  .song b, .song span { display: block; overflow-wrap: anywhere }
  b { font-weight: 500; font-size: 15px; line-height: 20px }
  h3 { font-size: 16px; line-height: 22px; font-weight: 500; margin: 12px 0 0 }
  .every { display: flex; gap: 14px; align-items: center; min-height: 44px; font-size: 14px; cursor: pointer }
  .none { padding: 24px 0 }
  @media (max-width: 760px) {
    li label { grid-template-columns: 20px 40px minmax(0, 1fr); row-gap: 2px }
    .why { grid-column: 3 }
  }
</style>
