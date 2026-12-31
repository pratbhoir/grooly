<script lang="ts">
  // A wide card, for a row that has only a few things in it.
  import type { Snippet } from 'svelte'
  import Icon from './Icon.svelte'
  let { href, title, sub, art, play }: { href: string; title: string; sub: string; art: Snippet; play: () => void } = $props()
</script>

<div class="tile"><a {href}><span class="pic">{@render art()}</span><span class="names"><span class="cut t1" {title}>{title}</span><span class="cut small soft">{sub}</span></span></a>
  <button type="button" class="i" aria-label="Play {title}" onclick={play}><Icon name="play" size={24} /></button></div>

<style>
  .tile { display: flex; align-items: center; gap: 8px; padding-right: 14px; border-radius: 14px; background: #1d1d1d; min-width: 0 }
  .tile:hover { background: #262626 }
  a { flex: 1; min-width: 0; display: flex; align-items: center; gap: 16px; padding: 8px; border-radius: 14px; text-decoration: none; color: #fff }
  .pic { width: 72px; flex: none; display: flex }
  .names { min-width: 0; display: flex; flex-direction: column }
  .t1 { font-size: 15px; line-height: 21px; font-weight: 500 }
  .i { width: 46px; height: 46px; background: rgba(255,255,255,.14) }
  .i:hover { background: #fff; color: #0f0f0f }
</style>
