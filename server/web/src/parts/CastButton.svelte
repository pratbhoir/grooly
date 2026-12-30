<script lang="ts">
  // Not for guests: the speakers are in the owner's home.
  import { me, over, player } from '../state.svelte'
  import Icon from './Icon.svelte'
  let { size = 22, box = 44 }: { size?: number; box?: number } = $props()
  const cast = $derived(player.cast)
  const label = $derived(cast.state === 'off' ? 'Play on a speaker' : `${cast.state === 'on' ? 'Playing on' : 'Connecting to'} ${cast.speaker?.name}`)
</script>

{#if !me.guest}<button type="button" class="i" class:on={cast.on} class:calling={cast.state === 'connecting'} style="width:{box}px;height:{box}px" aria-haspopup="dialog" aria-label={label} title={label} onclick={() => (over.cast = true)}><Icon name={cast.state === 'on' ? 'caston' : 'cast'} {size} /></button>{/if}

<style>
  .calling { animation: calling .8s infinite alternate }
  @keyframes calling { to { opacity: .4 } }
</style>
