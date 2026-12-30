<script lang="ts">
  // The details of one song, looked up.
  import { get, type Review } from '../api'
  import { over } from '../state.svelte'
  import Icon from './Icon.svelte'
  import Match from './Match.svelte'

  const song = over.find!
  let v = $state.raw<Review | null>(null), error = $state(''), waited = $state(0)
  const load = () => get<Review>('/found/' + song.id).then((x) => { v = x; error = '' }).catch((e) => (error = e.message))
  $effect(() => { load() })
  // The song may still be in the line to be looked up.
  $effect(() => { if (v?.state !== 'waiting' || waited > 90) return; const t = setTimeout(() => { waited++; load() }, 1000); return () => clearTimeout(t) })
  const shown = (el: HTMLDialogElement) => { el.showModal() }
  const changed = (next?: Review) => { if (next) v = next; else over.find = null }
</script>

<dialog use:shown onclose={() => (over.find = null)} aria-label="Find details">
  <div class="head"><h2>Find details</h2><button type="button" class="i" style="width:44px;height:44px" aria-label="Close" onclick={() => (over.find = null)}><Icon name="x" /></button></div>
  {#if error}<p class="err" role="alert">{error}</p><div><button type="button" class="f" onclick={load}>Try again</button></div>
  {:else if !v || (v.state === 'waiting' && waited <= 90)}<p class="soft" role="status">Looking up “{song.title}”…</p>
  {:else}
    {#if v.state === 'waiting'}<p class="soft">The music databases are slow to answer. You can search yourself, or come back later.</p>{/if}
    <Match {v} {changed} />
  {/if}
</dialog>

<style>
  dialog { border: 1px solid rgba(255,255,255,.12); background: #1d1d1d; color: #fff; font-family: Roboto, system-ui, sans-serif; padding: 24px; width: min(680px, 100vw); max-height: 92dvh; border-radius: 22px; box-sizing: border-box; overflow: auto }
  dialog[open] { display: flex; flex-direction: column; gap: 16px }
  dialog::backdrop { background: rgba(0,0,0,.65) }
  dialog :global(article) { padding: 0; background: none; border: 0 }
  @media (max-width: 760px) { dialog { width: 100vw; max-width: 100vw; height: 100dvh; max-height: 100dvh; margin: 0; border: 0; border-radius: 0 } }
</style>
