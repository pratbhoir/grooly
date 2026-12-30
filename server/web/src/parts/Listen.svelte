<script lang="ts" module>
  // Only one song is tried out at a time, and never through the player, so it does not count as a play.
  let playing: HTMLAudioElement | null = null
</script>

<script lang="ts">
  import { clock, get } from '../api'
  import { player, prefs } from '../state.svelte'
  import { lines, type Line } from '../words'
  import Icon from './Icon.svelte'
  let { id, ms, pick = null, label = 'Listening to your file', match = 0 }: { id: string; ms: number; pick?: number | null; label?: string; match?: number } = $props() // match is the suggested song's length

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

<div class="box">
  <div class="top">
    <button type="button" class="f solid round" aria-label={on ? 'Pause your file' : 'Play your file'} onclick={toggle}><Icon name={on ? 'pause' : 'play'} size={20} /></button>
    <div class="seek">
      <span class="cut label">{label}</span>
      <span class="line small soft"><span>{clock(at)}</span><input type="range" min="0" max={ms} step="1000" value={at} style="--at:{ms ? (100 * at) / ms : 0}%" aria-label="Place in your file" aria-valuetext="{clock(at)} of {clock(ms)}" oninput={(e) => go(+e.currentTarget.value)}><span>{clock(ms)}</span></span>
    </div>
    <span class="jumps" role="group" aria-label="Jump to">
      {#each [['Start', 0], ['Middle', 0.45], ['End', 0.8]] as const as [t, f]}<button type="button" class="f" onclick={() => go(ms * f)}>{t}</button>{/each}
    </span>
  </div>
  {#if error}<p class="err small" role="alert">{error}</p>{/if}
  {#if pick !== null}
    <div class="under">
      <div class="words">
        {#if words && words.length}
          <span class="small soft">Words of the suggested song, following your file</span>
          <p class="soft">{words[now - 1]?.text ?? ''}</p>
          <p class="now" aria-live="off">{words[now]?.text || '♪'}</p>
          <p class="soft">{words[now + 1]?.text ?? ''}</p>
        {:else if words}<p class="soft small" role="status">No timed words were found for this suggestion.</p>
        {:else}<button type="button" class="f" disabled={asking} onclick={follow}>{asking ? 'Looking…' : 'Follow the words'}</button>{/if}
      </div>
      {#if match}<dl class="small"><dt class="soft">Length</dt><dd>Yours {clock(ms)}</dd><dd class:good={Math.abs(match - ms) <= 3000}>Match {clock(match)}</dd></dl>{/if}
    </div>
  {/if}
</div>

<style>
  .box { display: flex; flex-direction: column; gap: 12px; padding: 14px; border-radius: 14px; background: rgba(255,255,255,.06) }
  .top { display: flex; align-items: center; gap: 14px; flex-wrap: wrap }
  .round { width: 44px; flex: none; padding: 0; display: inline-flex; align-items: center; justify-content: center; border-radius: 50% }
  .seek { flex: 1; min-width: 180px }
  .label { display: block; font-weight: 500 }
  .line { display: flex; align-items: center; gap: 10px; font-variant-numeric: tabular-nums }
  .jumps { display: flex; gap: 8px }
  .under { display: flex; gap: 14px; align-items: flex-start; justify-content: space-between }
  .words { display: flex; flex-direction: column; gap: 2px; min-width: 0; flex: 1 }
  .words p { overflow-wrap: anywhere }
  .words button { align-self: flex-start }
  .now { font-size: 18px; line-height: 26px; font-weight: 700 }
  dl { margin: 0; text-align: right; flex: none; font-variant-numeric: tabular-nums }
  dd { margin: 0 }
  .good { color: #8fe3a5; font-weight: 500 }
  @media (max-width: 760px) { .jumps { width: 100% } .jumps button { flex: 1 } }
</style>
