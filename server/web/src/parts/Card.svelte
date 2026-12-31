<script lang="ts">
  import type { Snippet } from 'svelte'
  import Icon from './Icon.svelte'
  let { href, title, sub = '', art, play, wrap = false, touch = false }: { href: string; title: string; sub?: string; art: Snippet; play?: () => void; wrap?: boolean; touch?: boolean } = $props()
</script>

<div class="box">
  <a class="c" {href}><span class="w">{@render art()}</span><span class="cut t1" {title}>{title}</span><span class={wrap ? 't2 wrap' : 't2 cut'}>{sub}</span></a>
  {#if play}<div class="on" class:touch><button type="button" class="go" aria-label="Play {title}" onclick={play}><Icon name="play" size={26} /></button></div>{/if}
</div>

<style>
  .box { position: relative; min-width: 0 }
  .t1 { font-size: 15px; line-height: 20px; font-weight: 500; margin-top: 12px }
  .t2 { font-size: 14px; line-height: 20px; color: #b3b3b3 }
  .wrap { display: -webkit-box; -webkit-line-clamp: 2; line-clamp: 2; -webkit-box-orient: vertical; overflow: hidden }
  .on { position: absolute; inset: 0 0 auto; aspect-ratio: 1; pointer-events: none }
  .go { position: absolute; right: 10px; bottom: 10px; width: 48px; height: 48px; border: 0; padding: 0; border-radius: 50%; background: #fff; color: #000; display: flex; align-items: center; justify-content: center; opacity: 0; box-shadow: 0 6px 20px rgba(0,0,0,.5); transition: opacity .15s; cursor: pointer; pointer-events: auto }
  .box:hover .go, .go:focus-visible { opacity: 1 }
  @media (hover: none) { .go { display: none } .touch .go { display: flex; opacity: 1 } }
</style>
