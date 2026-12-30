<script lang="ts">
  import { clock } from '../api'
  import { lyrics, type Line } from '../lyrics.svelte'
  import { over, player, router } from '../state.svelte'
  import CheckAgain from '../parts/CheckAgain.svelte'
  import Cover from '../parts/Cover.svelte'
  import Glow from '../parts/Glow.svelte'
  import Icon from '../parts/Icon.svelte'
  import Script from '../parts/Script.svelte'
  import Seek from '../parts/Seek.svelte'
  const s = $derived(player.song)
  $effect(() => { if (s) lyrics.load(s.id); else router.go('/', true) })
  const shown = $derived(lyrics.timed ? [-2, -1, 0, 1, 2].map((d) => ({ d, l: lyrics.lines[lyrics.now + d] })) : [])
  let lock: WakeLockSentinel | null = null
  $effect(() => { // the screen stays on while singing
    navigator.wakeLock?.request('screen').then((l) => (lock = l)).catch(() => {})
    return () => { lock?.release() }
  })
</script>

{#snippet words(l: Line)}{l.text || (lyrics.timed ? '♪' : '\u00a0')}{#if l.was}<span class="was" dir="auto">{l.was}</span>{/if}{/snippet}
<svelte:window onkeydown={(e) => { if (e.key === 'Escape' && !e.defaultPrevented && !over.busy) router.back('/playing') }} />
{#if s}
<div class="app sing">
  <Glow id={s.albumId} full />
  <header><Cover id={s.albumId} size={52} r={8} /><div style="flex:1;min-width:0"><h1 class="cut">{s.title}</h1><p class="cut soft">{s.artist}</p></div>{#if lyrics.foreign && lyrics.state === 'ready'}<div class="script"><Script /></div>{/if}<button type="button" class="i b" aria-label="Close Sing" onclick={() => router.back('/playing')}><Icon name="x" size={28} /></button></header>
  <main aria-label="Lyrics">
    {#if lyrics.state === 'loading'}<p class="msg">Looking for the words…</p>
    {:else if lyrics.state !== 'ready'}<p class="msg">{lyrics.state === 'music' ? '♪ This song has no words.' : lyrics.state === 'error' ? 'The lyrics could not be loaded.' : 'No lyrics for this song.'}</p>{#if lyrics.state !== 'error'}<div class="note"><CheckAgain /></div>{/if}
    {:else if lyrics.timed}{#each shown as { d, l } (d)}<p class="v" dir="auto" class:now={d === 0} class:past={d < 0} class:far={Math.abs(d) === 2}>{#if l}{@render words(l)}{:else}{ lyrics.now + d === -1 && d === 0 ? '♪' : '\u00a0'}{/if}</p>{/each}
    {:else}<div class="note"><span class="small soft">These words have no times, so they do not move with the song.</span><CheckAgain /></div><div class="plain">{#each lyrics.lines as l}<p dir="auto">{@render words(l)}</p>{/each}</div>{/if}
  </main>
  <footer><button type="button" class="i b" aria-label="Previous song" onclick={() => player.prev()}><Icon name="prev" size={28} /></button><button type="button" class="i solid" style="width:60px;height:60px" aria-label={player.playing ? 'Pause' : 'Play'} onclick={() => player.toggle()}><Icon name={player.playing ? 'pause' : 'play'} size={30} /></button><button type="button" class="i b" aria-label="Next song" onclick={() => player.next()}><Icon name="next" size={28} /></button><span class="num hide">{clock(player.time)}</span><Seek h={5} /><span class="num hide">{clock(player.length)}</span></footer>
</div>
{/if}

<style>
  .sing { flex-direction: column; height: 100vh; height: 100dvh; overflow: hidden; padding-bottom: 0 }
  .b { width: 48px; height: 48px }
  header, footer { position: relative; display: flex; align-items: center; gap: 14px; padding: 24px 32px }
  footer { width: 100%; max-width: 1200px; margin: 0 auto; padding-bottom: 32px }
  h1 { font-size: 18px !important; line-height: 25px !important }
  main { position: relative; flex: 1; min-height: 0; display: flex; flex-direction: column; justify-content: center; gap: clamp(16px, 3.4vh, 34px); padding: 8px 32px; text-align: center }
  .v { font: 900 clamp(22px, 3vw, 42px)/1.22 Roboto, 'Nirmala UI', 'Noto Sans Devanagari', 'Noto Sans Gurmukhi', system-ui, sans-serif; color: rgba(255,255,255,.66); overflow-wrap: anywhere }
  .past { color: rgba(255,255,255,.5) }
  .now { font-size: clamp(34px, 5vw, 72px); color: #fff }
  .note { display: flex; flex-wrap: wrap; justify-content: center; align-items: center; gap: 10px }
  .plain { overflow: auto; min-height: 0; max-height: 100%; font-size: 26px; line-height: 40px; font-weight: 700 }
  .was { display: block; font-size: .5em; font-weight: 500; line-height: 1.5; opacity: .92 }
  .script { width: 340px }
  .msg { font-size: 24px; font-weight: 700 }
  @media (max-width: 760px) { header, footer { padding: 16px } header { flex-wrap: wrap } .script { order: 9; width: 100% } .far { display: none } }
</style>
