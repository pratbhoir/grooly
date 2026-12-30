<script lang="ts">
  // An artist: their picture, or else one of their albums, or else the first letters of their name.
  import { face, hue } from '../api'
  import { picture } from '../state.svelte'
  type Of = { id: string; name: string; cover?: string; picture?: number }
  let { of, size = 48, lazy = true, shadow = false }: { of: Of; size?: number | string; lazy?: boolean; shadow?: boolean } = $props()
  let failed = $state<string[]>([])
  const step = $derived(typeof size === 'number' && size <= 64 ? 96 : typeof size === 'number' && size > 220 ? 800 : 320)
  const src = $derived([of.picture ? face(of, step) : '', of.cover && of.cover !== '0' ? picture(of.cover, step) : ''].find((x) => x && !failed.includes(x)))
  const h = $derived(hue(of.id))
  const first = $derived(of.name.replace(/^the /i, '').split(/[\s-]+/).map((w) => [...w].find((c) => /[\p{L}\p{N}]/u.test(c))).filter(Boolean).slice(0, 2).join('').toUpperCase())
  const box = $derived(`${typeof size === 'number' ? `width:${size}px` : `width:${size}`};aspect-ratio:1;border-radius:50%;flex:none;${shadow ? 'box-shadow:0 24px 60px rgba(0,0,0,.5);' : ''}`)
</script>

{#if src}<img {src} alt="" loading={lazy ? 'lazy' : 'eager'} decoding="async" onerror={() => (failed = [...failed, src])} style="{box}object-fit:cover;display:block;background:#1d1d1d">
{:else}<span aria-hidden="true" style="{box}--h:{h}"><svg viewBox="0 0 100 100"><text x="50" y="51" text-anchor="middle" dominant-baseline="central">{first || '?'}</text></svg></span>{/if}

<style>
  span { display: flex; background: linear-gradient(150deg, hsl(var(--h) 26% 27%), hsl(var(--h) 30% 13%)) }
  svg { width: 100%; height: 100%; display: block }
  text { font: 700 34px Roboto, system-ui, sans-serif; fill: hsl(var(--h) 30% 76%) }
</style>
