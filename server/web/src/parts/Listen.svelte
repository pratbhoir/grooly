<script lang="ts" module>
  // Only one song is tried out at a time, and never through the player, so it does not count as a play.
  let playing: HTMLAudioElement | null = null
</script>

<script lang="ts">
  import { clock, get } from '../api'
  import { player, prefs } from '../state.svelte'
  import { lines, type Line } from '../words'
  import Icon from './Icon.svelte'
  let { id, ms, pick = null }: { id: string; ms: number; pick?: number | null } = $props()

  let audio: HTMLAudioElement | null = null
  let on = $state(false), at = $state(0), error = $state('')
  let words = $state.raw<Line[] | null>(null), asking = $state(false)
  const now = $derived(words ? words.reduce((i, l, n) => (l.at <= at + 250 ? n : i), -1) : -1)

  function make() {
    if (audio) return audio
    const a = new Audio(`/api/v1/songs/${id}/audio?quality=${prefs.quality}${new Audio().canPlayType('audio/ogg; codecs=opus') ? '' : '&as=aac'}`)
    a.ontimeupdate = () => (at = a.currentTime * 1000)
    a.onplay = () => (on = true)
    a.onpause = () => (on = false)
    a.onerror = () => (error = 'This song could not be played.')
    return (audio = a)
  }
  function go(from?: number) {
    const a = make()
    if (from !== undefined) a.currentTime = from / 1000
    if (playing && playing !== a) playing.pause()
    playing = a
    if (player.playing && !player.cast.on) player.pause()
    error = ''
    a.play().catch(() => (error = 'This song could not be played.'))
  }
  export const toggle = () => (on ? audio?.pause() : go())
  async function follow() {
    asking = true
    error = ''
    try {
      const r = await get<{ text: string }>(`/found/${id}/words?pick=${pick}`)
      words = lines(r.text, true)
      if (words.length) go()
    } catch (e) { error = (e as Error).message }
    asking = false
  }
  $effect(() => { pick; words = null })
  $effect(() => { if (player.playing && !player.cast.on) audio?.pause() })
  $effect(() => () => { if (audio) { audio.pause(); audio.removeAttribute('src'); audio.load() } })
</script>

<div class="row listen">
  <button type="button" class="f solid round" aria-label={on ? 'Pause your file' : 'Play your file'} onclick={toggle}><Icon name={on ? 'pause' : 'play'} size={20} /></button>
  <span class="small soft at">{clock(at)} / {clock(ms)}</span>
  <span class="row jumps" role="group" aria-label="Jump to">
    {#each [['Start', 0], ['Middle', 0.45], ['End', 0.8]] as const as [t, f]}<button type="button" class="f" onclick={() => go(ms * f)}>{t}</button>{/each}
  </span>
  {#if pick !== null}<button type="button" class="f" disabled={asking} onclick={follow}>{asking ? 'Looking…' : 'Follow the words'}</button>{/if}
</div>
{#if error}<p class="err small" role="alert">{error}</p>{/if}
{#if words && !words.length}<p class="soft small" role="status">No timed words were found for this suggestion.</p>
{:else if words}
  <div class="words">
    <p class="now">{words[now]?.text || '♪'}</p>
    <p class="soft">{words[now + 1]?.text ?? ''}</p>
    <p class="small soft">If these match the singing, this is very likely the right song.</p>
  </div>
{/if}

<style>
  .listen, .jumps { gap: 8px }
  .round { width: 44px; padding: 0; display: inline-flex; align-items: center; justify-content: center; border-radius: 50% }
  .at { min-width: 86px; font-variant-numeric: tabular-nums }
  .words { padding: 10px 14px; border-radius: 12px; background: rgba(255,255,255,.07); display: flex; flex-direction: column; gap: 4px }
  .now { font-size: 18px; line-height: 26px; font-weight: 500 }
  .words p { overflow-wrap: anywhere }
</style>
