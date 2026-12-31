<script lang="ts">
  // Archiving a request whose playlist is tracked: it can go on, or stop here.
  import { post, type Request } from '../api'
  import { trying } from '../state.svelte'
  import Sheet from './Sheet.svelte'
  let { r, close, done }: { r: Request; close: () => void; done: () => void } = $props()
  let busy = $state(false)
  async function go(untrack: boolean) {
    busy = true
    if (await trying(() => post(`/requests/${r.id}/archive`, { untrack }), untrack ? 'Archived, and not tracked any more' : 'Archived. The playlist is still tracked')) { done(); close() }
    busy = false
  }
</script>

<Sheet title="Stop tracking “{r.name}” too?" sub="Songs that are here stay either way. If you keep tracking it, the request comes back when new songs are added." {close}>
  <div class="row" style="gap:10px;flex-wrap:wrap"><button type="button" class="p solid" disabled={busy} onclick={() => go(true)}>Archive and stop tracking</button><button type="button" class="p" disabled={busy} onclick={() => go(false)}>Keep tracking</button></div>
</Sheet>
