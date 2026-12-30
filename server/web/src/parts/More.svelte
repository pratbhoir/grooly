<script lang="ts" generics="T">
  // Loads a long list piece by piece while scrolling.
  import type { Snippet } from 'svelte'
  import { get } from '../api'
  let { path, step = 60, show, empty = 'Nothing here yet.' }: { path: string; step?: number; show: Snippet<[T[]]>; empty?: string } = $props()
  let list = $state.raw<T[]>([]), end = $state(false), error = $state(''), busy = false, at = ''
  async function more() {
    if (busy || end) return
    busy = true
    const p = path
    try {
      const l = await get<T[]>(`${p}${p.includes('?') ? '&' : '?'}limit=${step}&skip=${list.length}`)
      if (p !== at) return
      list = [...list, ...l]
      end = l.length < step
      error = ''
    } catch (e) { error = (e as Error).message } finally { busy = false; if (p !== at) more() }
  }
  $effect(() => { if (path !== at) { at = path; list = []; end = false; more() } })
  const watch = (el: HTMLElement) => {
    const o = new IntersectionObserver((e) => { if (e[0].isIntersecting) more() }, { rootMargin: '1200px' })
    o.observe(el)
    return { destroy: () => o.disconnect() }
  }
</script>

{@render show(list)}
{#if error}<div class="empty"><p>{error}</p><button type="button" class="f" onclick={more}>Try again</button></div>
{:else if end && !list.length}<p class="empty">{empty}</p>
{:else if !end}{#key list.length}<div use:watch style="height:60px"></div>{/key}{/if}
