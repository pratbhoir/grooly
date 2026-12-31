<script lang="ts">
  import { post, type Request } from '../api'
  import { notes } from '../state.svelte'
  import Sheet from './Sheet.svelte'
  let { r, close, done }: { r: Request; close: () => void; done: () => void } = $props()
  const reasons = ['Too many songs', 'We have it already', 'Not for this library', 'Too long']
  let text = $state(''), error = $state(''), busy = $state(false)
  const later = $derived(r.state !== 'asked')
  async function go(e: SubmitEvent) {
    e.preventDefault()
    busy = true
    try { await post(`/requests/${r.id}/decline`, { reason: text }); notes.say(later ? 'The new songs are left out' : 'Rejected'); done(); close() } catch (x) { error = (x as Error).message }
    busy = false
  }
</script>

<Sheet title={later ? `Leave out the new songs of “${r.name}”?` : `Reject “${r.name}”?`} sub={later ? 'The songs that are here stay. Grooly does not ask about these again.' : `${r.by} sees your reason and can change the list and ask again.`} {close}>
  <form onsubmit={go}>
    {#if !later}<div class="tabs" role="group" aria-label="Reason">{#each reasons as x}<button type="button" class="f" aria-pressed={text === x} onclick={() => (text = text === x ? '' : x)}>{x}</button>{/each}</div>{/if}
    <label>Your message (you can leave this empty)<textarea class="in" maxlength="300" bind:value={text}></textarea></label>
    {#if error}<p class="err" role="alert">{error}</p>{/if}
    <div class="row" style="gap:10px"><button class="p solid" disabled={busy}>{later ? 'Leave them out' : 'Reject'}</button><button type="button" class="p" onclick={close}>Go back</button></div>
  </form>
</Sheet>

<style>
  form { display: flex; flex-direction: column; gap: 18px }
  label { display: flex; flex-direction: column; gap: 8px; font-size: 15px; font-weight: 500 }
  textarea { height: 96px; padding: 12px 16px; line-height: 24px; resize: vertical }
</style>
