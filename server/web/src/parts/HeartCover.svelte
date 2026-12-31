<script lang="ts">
  // The cover on the player. Two quick taps, or a double click, add the song to favourites or take it out.
  import type { Snippet } from 'svelte'
  import { icons } from '../icons'
  let { of, on, toggle, button, flying = $bindable(false), children }: { of: string; on: boolean; toggle?: () => void; button?: HTMLElement; flying?: boolean; children: Snippet } = $props()
  let box: HTMLElement, dim: HTMLElement, burst: HTMLElement, sky: HTMLElement
  let run = 0, moving: Animation[] = []

  function stop() {
    run++
    for (const a of moving) a.cancel()
    moving = []
    burst?.replaceChildren()
    sky?.replaceChildren()
    flying = false
  }
  $effect(() => { of; return stop }) // another song, or the page is left

  // ---------- The gesture
  type Tap = { x: number; y: number; t: number } | null
  let down: Tap = null, last: Tap = null, mouse = false, busy = 0
  const rest = (t: number, ms: number) => (busy = Math.max(busy, t + ms)) // however many quick taps follow, they count once
  function press(e: PointerEvent) { mouse = e.pointerType === 'mouse'; down = e.isPrimary && !e.button ? { x: e.clientX, y: e.clientY, t: e.timeStamp } : null }
  function lift(e: PointerEvent) {
    const d = down
    down = null
    if (!d || mouse || !toggle) return
    if (Math.hypot(e.clientX - d.x, e.clientY - d.y) > 12 || e.timeStamp - d.t > 350) { last = null; return }
    if (e.timeStamp < busy) { last = null; rest(e.timeStamp, 300); return }
    if (last && d.t - last.t < 300 && Math.hypot(d.x - last.x, d.y - last.y) < 48) { last = null; act(e.timeStamp, d.x, d.y) } else last = d
  }
  function twice(e: MouseEvent) {
    e.preventDefault()
    if (!mouse || !toggle) return
    if (e.timeStamp < busy) rest(e.timeStamp, 300); else act(e.timeStamp, e.clientX, e.clientY)
  }
  function act(t: number, x: number, y: number) {
    rest(t, 450)
    const add = !on, r = box.getBoundingClientRect(), edge = Math.min(64, r.width / 2)
    const within = (v: number, a: number, z: number) => Math.min(Math.max(v, a + edge), z - edge)
    stop()
    if (navigator.vibrate) try { navigator.vibrate(add ? 14 : 8) } catch { /* not allowed here */ }
    ;(add ? love : leave)(within(x, r.left, r.right) - r.left, within(y, r.top, r.bottom) - r.top, r)
    toggle!()
  }

  // ---------- The pictures. Positions count from the corner of the cover.
  const calm = () => matchMedia('(prefers-reduced-motion: reduce)').matches
  function play(el: HTMLElement, frames: Keyframe[], duration: number, more: KeyframeAnimationOptions = {}, then?: () => void) {
    const a = el.animate(frames, { duration, easing: 'ease-out', fill: 'both', ...more }), mine = run
    moving.push(a)
    a.finished.then(() => { if (mine === run) { then?.(); a.cancel() } }, () => {})
  }
  function heart(side = '') {
    const el = document.createElement('div')
    el.className = 'big ' + side
    el.innerHTML = `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round">${icons.heartf}</svg>`
    sky.append(el)
    return el
  }
  const shade = (most: number, from: number, to: number, ms: number) => play(dim, [{ opacity: 0 }, { opacity: most, offset: from }, { opacity: most, offset: to }, { opacity: 0 }], ms, { easing: 'linear' })
  const bump = (low: number, high: number) => button && !calm() && play(button, [{ transform: `scale(${low})` }, { transform: `scale(${high})`, offset: .45 }, { transform: 'none' }], 300)

  function love(x: number, y: number, r: DOMRect) {
    const at = (s: number, turn = 0, a = x, b = y) => `translate(${a}px,${b}px) scale(${s}) rotate(${turn}deg)`
    const h = heart()
    if (calm()) {
      shade(.5, .2, .7, 900)
      return play(h, [{ transform: at(1), opacity: 0 }, { transform: at(1), opacity: 1, offset: .2 }, { transform: at(1), opacity: 1, offset: .7 }, { transform: at(1), opacity: 0 }], 900, {}, () => h.remove())
    }
    flying = true
    shade(.5, .13, .81, 940) // dark until the heart has left, or it would be lost on a white cover
    for (let i = 0; i < 10; i++) {
      const b = document.createElement('i'), long = [16, 26, 20, 30, 22][i % 5]
      b.style.cssText = `height:${long}px;margin-top:${-long / 2}px`
      burst.append(b)
      const out = (far: number, s: number) => `translate(${x}px,${y}px) rotate(${i * 36}deg) translateY(${-far}px) scaleY(${s})`
      play(b, [{ transform: out(34, .2), opacity: 0 }, { transform: out(70, 1), opacity: 1, offset: .4 }, { transform: out(98, .1), opacity: 0 }], 460, { delay: 90, easing: 'cubic-bezier(.2,.7,.3,1)' }, () => b.remove())
    }
    play(h, [{ transform: at(.2, -14), opacity: 0 }, { transform: at(1.16, -6), opacity: 1, offset: .5 }, { transform: at(.95, 2), opacity: 1, offset: .76 }, { transform: at(1), opacity: 1 }], 320, {}, () => {
      const b = button?.getBoundingClientRect(), c = box.getBoundingClientRect()
      const bx = b ? b.left + b.width / 2 - c.left : r.width / 2, by = b ? b.top + b.height / 2 - c.top : r.height
      play(h, [{ transform: at(1) }, { transform: at(1.06, 0, x, y - 8), offset: .2 }, { transform: at(.62, 8, x + (bx - x) * .45, y + (by - y) * .35), offset: .6 }, { transform: at(.25, 0, bx, by) }], 400, { delay: 170, easing: 'cubic-bezier(.5,0,.4,1)' }, () => { h.remove(); flying = false; bump(.7, 1.28) })
    })
  }
  function leave(x: number, y: number) {
    const still = calm()
    shade(.46, .09, .72, still ? 900 : 780)
    if (!still) bump(.72, 1)
    for (const d of [-1, 1]) {
      const h = heart(d < 0 ? 'l' : 'r'), at = (dx: number, dy: number, turn: number, s = 1) => `translate(${x + d * dx}px,${y + dy}px) rotate(${d * turn}deg) scale(${s})`
      if (still) play(h, [{ transform: at(7, 0, 6), opacity: 0 }, { transform: at(7, 0, 6), opacity: 1, offset: .2 }, { transform: at(7, 0, 6), opacity: 1, offset: .7 }, { transform: at(7, 0, 6), opacity: 0 }], 900, {}, () => h.remove())
      else play(h, [{ transform: at(0, 0, 0), opacity: 0 }, { transform: at(0, 0, 0), opacity: 1, offset: .05 }, { transform: at(8, 0, 7), opacity: 1, offset: .14, easing: 'ease-out' }, { transform: at(13, -3, 10), opacity: 1, offset: .45, easing: 'cubic-bezier(.5,0,.8,.6)' }, { transform: at(34, 66, 32, .9), opacity: 0 }], 740, { easing: 'linear' }, () => h.remove())
    }
  }
</script>

<!-- The heart button beside the title does the same for the keyboard and for screen readers. -->
<!-- svelte-ignore a11y_no_static_element_interactions -->
<div class="box" bind:this={box} onpointerdown={press} onpointerup={lift} onpointercancel={() => (down = last = null)} ondblclick={twice}>
  {@render children()}
  <div class="dim" bind:this={dim}></div>
  <div class="burst" aria-hidden="true" bind:this={burst}></div>
  <div class="sky" aria-hidden="true" bind:this={sky}></div>
</div>

<style>
  .box { position: relative; touch-action: manipulation; user-select: none; -webkit-user-select: none; -webkit-touch-callout: none }
  .box :global(img) { -webkit-user-drag: none; pointer-events: none }
  .dim, .burst, .sky { position: absolute; inset: 0; pointer-events: none }
  .dim, .burst { border-radius: 10px; overflow: hidden }
  .dim { background: #000; opacity: 0 }
  .sky { z-index: 3 }
  .burst :global(i), .sky :global(.big) { position: absolute; left: 0; top: 0 }
  .burst :global(i) { width: 7px; margin-left: -3.5px; border-radius: 4px; background: #fff }
  .sky :global(.big) { width: 112px; height: 112px; margin: -56px 0 0 -56px; color: #fff; filter: drop-shadow(0 6px 16px rgba(0,0,0,.45)) }
  .sky :global(svg) { display: block; width: 100%; height: 100% }
  .sky :global(.l svg) { clip-path: polygon(0 0, 50% 0, 50% 30%, 43% 44%, 56% 58%, 48% 72%, 50% 100%, 0 100%) }
  .sky :global(.r svg) { clip-path: polygon(100% 0, 50% 0, 50% 30%, 43% 44%, 56% 58%, 48% 72%, 50% 100%, 100% 100%) }
</style>
