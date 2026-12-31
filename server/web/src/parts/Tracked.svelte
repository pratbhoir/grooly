<script lang="ts">
  // A short word that says a playlist is tracked, or that somebody would like it to be.
  import type { Request } from '../api'
  import { isTracked } from '../requests'
  import Icon from './Icon.svelte'
  let { r }: { r: Request } = $props()
  const on = $derived(isTracked(r))
</script>

{#if on || r.wanted}<span class="tracked" class:asks={!on} class:bad={on && !!r.trouble}><Icon name="track" size={15} />{on ? 'Tracked' : 'Tracking asked for'}</span>{/if}

<style>
  .tracked { display: inline-flex; align-items: center; gap: 6px; height: 24px; padding: 0 10px 0 8px; border-radius: 12px; background: rgba(255,255,255,.12); color: #fff; font-size: 13px; font-weight: 500; white-space: nowrap; vertical-align: middle }
  .asks, .bad { color: #f5c56b; background: rgba(245,197,107,.14) }
</style>
