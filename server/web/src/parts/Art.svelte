<script lang="ts">
  // The cover of an automatic playlist: four sound bars filled with its albums.
  import { picture } from '../state.svelte'
  let { keyName, covers, color, size = '100%', r = 8 }: { keyName: string; covers: string[]; color: number; size?: number | string; r?: number } = $props()
  const n = $derived([...keyName].reduce((h, c) => (h * 31 + c.charCodeAt(0)) >>> 0, 7))
  const shapes = [[38, 66, 84, 54], [62, 84, 48, 70], [78, 52, 70, 40], [30, 50, 68, 86], [84, 40, 84, 40], [52, 86, 72, 60], [86, 66, 48, 30]]
  const hues = [283, 200, 131, 328, 224, 26, 172, 350]
  const w = $derived(typeof size === 'number' ? size + 'px' : size)
</script>

<span aria-hidden="true" style="width:{w};aspect-ratio:1;border-radius:{r}px;background:hsl({hues[color % hues.length]} 40% 14%);display:flex;align-items:center;justify-content:center;gap:5.5%;flex:none">
  {#each shapes[n % shapes.length] as h, i}
    <span style="width:15%;height:{h}%;border-radius:99px;overflow:hidden;display:block;background:hsl({hues[color % hues.length]} 34% 34%)">
      {#if covers.length}<img src={picture(covers[i % covers.length], 320)} alt="" loading="lazy" onerror={(e) => ((e.currentTarget as HTMLElement).style.visibility = 'hidden')} style="width:100%;height:100%;object-fit:cover;display:block">{/if}
    </span>
  {/each}
</span>
