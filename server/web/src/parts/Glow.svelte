<script lang="ts">
  // The colours of a cover, fading into black.
  import { face as portrait, hue } from '../api'
  import { picture } from '../state.svelte'
  let { id, face, full = false }: { id?: string; face?: { id: string; picture?: number }; full?: boolean } = $props()
  const src = $derived(face ? portrait(face, 96) : id ? picture(id, 96) : '')
</script>

{#if id && id !== '0'}
  {#key src}<div aria-hidden="true" class:full style="--h:{hue(id)}"><img {src} alt="" onerror={(e) => ((e.currentTarget as HTMLElement).parentElement!.classList.add('plain'))}><span></span></div>{/key}
{/if}

<style>
  div { position: absolute; z-index: -1; inset: 0 0 auto calc(var(--rail, 0px) * -1); height: 620px; overflow: hidden; pointer-events: none; animation: in .6s; -webkit-mask-image: linear-gradient(#000, rgba(0,0,0,.62) 45%, transparent); mask-image: linear-gradient(#000, rgba(0,0,0,.62) 45%, transparent) }
  img { position: absolute; left: -12%; top: -55%; width: 124%; height: 190%; object-fit: cover; filter: blur(72px) saturate(1.5); opacity: .7 }
  div:global(.plain) { background: linear-gradient(115deg, hsl(var(--h) 32% 34%), hsl(var(--h) 34% 16%) 60%, #000) }
  div:global(.plain) img { display: none }
  span { position: absolute; inset: 0; background: rgba(0,0,0,.36) }
  .full { inset: 0; height: auto; -webkit-mask-image: none; mask-image: none }
  .full img { top: -25%; height: 150%; opacity: .9; filter: blur(90px) saturate(1.4) }
  .full span { background: linear-gradient(rgba(0,0,0,.46), rgba(0,0,0,.46) 45%, rgba(0,0,0,.82)) }
  @keyframes in { from { opacity: 0 } }
  @media (prefers-reduced-motion: reduce) { div { animation: none } }
</style>
