<script lang="ts">
  import Cover from './Cover.svelte'
  let { covers, size = 48, r = 8 }: { covers: string[]; size?: number | string; r?: number } = $props()
  const w = $derived(typeof size === 'number' ? size + 'px' : size)
</script>

{#if covers.length < 4}
  <Cover id={covers[0]} {size} {r} />
{:else}
  <span style="width:{w};aspect-ratio:1;border-radius:{r}px;overflow:hidden;display:grid;grid-template-columns:repeat(2,minmax(0,1fr));flex:none">
    {#each covers.slice(0, 4) as c}<Cover id={c} size="100%" r={0} />{/each}
  </span>
{/if}
