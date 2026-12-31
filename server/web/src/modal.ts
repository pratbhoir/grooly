// Opens a dialog whose Escape key goes back one step. A browser may close dialogs by itself on a second Escape
// or on a phone's back gesture, several at once and without asking the page, so only the one on top answers,
// and one that was closed is opened again for the page to decide.
type Way = { esc: () => void; first?: () => void }
const open: { el: HTMLDialogElement; way: Way }[] = []
let last = 0
function back() {
  if (performance.now() - last < 60) return // the same key or gesture, told twice
  last = performance.now()
  open[open.length - 1]?.way.esc()
}
if (typeof window !== 'undefined') window.addEventListener('keydown', (e) => {
  if (e.key !== 'Escape' || e.isComposing || !open.length) return
  e.preventDefault()
  e.stopPropagation()
  back()
}, true)

export function modal(el: HTMLDialogElement, way: Way) {
  const me = { el, way }, from = document.activeElement as HTMLElement | null
  open.push(me)
  el.addEventListener('cancel', (e) => { if (e.target === el) { e.preventDefault(); back() } })
  el.addEventListener('close', (e) => { if (e.target === el && el.isConnected) { el.showModal(); back() } })
  el.showModal()
  way.first?.()
  return {
    update(n: Way) { me.way = n },
    destroy() {
      open.splice(open.indexOf(me), 1)
      const top = open[open.length - 1]?.el
      setTimeout(() => { if (from?.isConnected && document.activeElement === document.body && (!top || top.contains(from))) from.focus({ preventScroll: true }) })
    },
  }
}
