<script lang="ts">
  import { clock } from '../api'
  import { player } from '../state.svelte'
  let { h = 4 }: { h?: number } = $props()
  let drag = $state<number | null>(null)
  const at = $derived(drag ?? player.time)
</script>

<input type="range" aria-label="Song position" aria-valuetext="{clock(at)} of {clock(player.length)}" min="0" max={Math.max(player.length, 1)} step="1000" value={at}
  style="--h:{h}px;--at:{player.length ? (100 * at) / player.length : 0}%" oninput={(e) => (drag = +e.currentTarget.value)} onchange={(e) => { player.seek(+e.currentTarget.value); drag = null }}>
