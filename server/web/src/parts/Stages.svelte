<script lang="ts">
  // How far a request is: ready, downloading, and what needs somebody.
  import type { Request } from '../api'
  let { r, now = 0, h = 6 }: { r: Request; now?: number; h?: number } = $props() // now: how much of the song in the making is done, 0 to 1
  const w = (n: number) => `${(100 * n) / Math.max(r.total, 1)}%`
</script>

<div class="track" style="height:{h}px;border-radius:{h / 2}px" role="img" aria-label="{r.here} of {r.total} ready"><span style="width:{w(r.here)};background:#fff"></span><span style="width:{w(now)};background:#8fb4ea"></span><span style="width:{w(r.look + r.new)};background:#f5c56b"></span></div>

<style>
  .track { display: flex; width: 100%; overflow: hidden; background: rgba(255,255,255,.16) }
  .track span { display: block; transition: width .4s }
</style>
