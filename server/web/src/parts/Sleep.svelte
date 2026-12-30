<script lang="ts">
  // The sleep timer button. While it runs, wide says in words when the music stops.
  import { over, player, sleepMenu, sleepText } from '../state.svelte'
  import Icon from './Icon.svelte'
  let { size = 22, box = 44, wide = false }: { size?: number; box?: number; wide?: boolean } = $props()
  const open = (e: MouseEvent) => over.open(e, sleepMenu())
</script>

{#if wide && player.sleep !== null}
  <button type="button" class="p say" aria-haspopup="menu" aria-label="Sleep timer: {sleepText()}" onclick={open}><Icon name="moon" size={20} /><span>{sleepText()}</span></button>
{/if}
<button type="button" class="i" class:other={wide && player.sleep !== null} class:on={player.sleep !== null} style="width:{box}px;height:{box}px" aria-haspopup="menu" title={player.sleep === null ? 'Sleep timer' : sleepText()} aria-label={player.sleep === null ? 'Sleep timer' : `Sleep timer: ${sleepText()}`} onclick={open}><Icon name="moon" {size} /></button>

<style>
  .say { height: 44px; font-size: 14px; padding: 0 16px 0 13px }
  .other { display: none }
  @media (max-width: 760px) { .say { display: none } .other { display: inline-flex } }
</style>
