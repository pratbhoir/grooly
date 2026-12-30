<script lang="ts">
  import { hue } from '../api'
  import { picture } from '../state.svelte'
  import Icon from './Icon.svelte'
  // from: the picture of a pasted link, in place of an album here.
  let { id, from = '', size = 48, r = 6, round = false, lazy = true, shadow = false }: { id?: string; from?: string; size?: number | string; r?: number; round?: boolean; lazy?: boolean; shadow?: boolean } = $props()
  let failed = $state('')
  const px = $derived(typeof size === 'number' ? size : 320)
  const src = $derived(from ? '/api/v1/requests/picture?u=' + encodeURIComponent(from) : id && id !== '0' ? picture(id, px <= 64 ? 96 : px <= 320 ? 320 : 800) : '')
  const h = $derived(hue(id ?? from))
  const box = $derived(`${typeof size === 'number' ? `width:${size}px;height:${size}px` : `width:${size};aspect-ratio:1`};border-radius:${round ? '50%' : r + 'px'};${shadow ? 'box-shadow:0 24px 60px rgba(0,0,0,.5);' : ''}`)
</script>

{#if src && failed !== src}
  <img {src} alt="" loading={lazy ? 'lazy' : 'eager'} decoding="async" onerror={() => (failed = src)} style="{box}object-fit:cover;display:block;flex:none;background:#1d1d1d">
{:else}
  <span style="{box}display:flex;align-items:center;justify-content:center;flex:none;background:linear-gradient(150deg,hsl({h} 26% 27%),hsl({h} 30% 11%));color:hsl({h} 24% 62%)"><Icon name="bars" size="38%" /></span>
{/if}
