<script lang="ts">
  // Settings > Playback: how music sounds in this browser.
  import { get } from '../api'
  import { canFade, over, player, prefs, sleepMenu, sleepText, type Quality } from '../state.svelte'
  import Choose from './Choose.svelte'
  import Switch from './Switch.svelte'
  let levels = $state<{ known: number; all: number; heard: number } | null>(null)
  get<{ known: number; all: number; heard: number }>('/levels').then((v) => (levels = v)).catch(() => {})
  let offered = $state.raw<Quality[] | null>(null)
  get<Quality[]>('/qualities').then((v) => (offered = v)).catch(() => {})
  const qualities = [['original', 'Original', 'The file as it is', 'depends on the file'], ['high', 'High', 'Hard to tell from the original', 'about 115 MB an hour'], ['normal', 'Normal', 'Fine for most headphones', 'about 58 MB an hour'], ['saving', 'Saving', 'For a weak connection', 'about 29 MB an hour']] as const
  // The owner may offer less than what was chosen here; the server then sends its best.
  const quality = $derived(!offered || offered.includes(prefs.quality) ? prefs.quality : offered[0])
  const between = { off: 'The next song starts when the last one has ended.', none: 'The next song is ready in time, so live albums and mixes stay whole.', fade: 'One song fades into the next. Songs of an album played in order still follow each other as they were made.' }
  const known = $derived(!levels || levels.known === levels.all ? '' : levels.known ? ` Known for ${levels.known.toLocaleString('en')} of ${levels.all.toLocaleString('en')} songs so far.` : ' No song here says how loud it is yet, so nothing changes for now.')
</script>

<div class="two">
  <section class="sec"><h2>Sound</h2><div>
    <div class="set first"><span class="t"><b>Between songs</b><span class="small soft">{between[prefs.between]}</span></span></div>
    <div style="padding-bottom:16px"><Choose label="Between songs" items={[['off', 'As it is'], ['none', 'No gaps'], ...(canFade ? [['fade', 'Fade'] as const] : [])]} value={prefs.between} pick={(between) => prefs.set({ between })} /></div>
    {#if prefs.between === 'fade'}<label class="long"><span>Fade {prefs.fade} s</span><input type="range" min="1" max="12" step="1" aria-label="Length of the fade in seconds" value={prefs.fade} style="--h:5px;--at:{((prefs.fade - 1) / 11) * 100}%" oninput={(e) => prefs.set({ fade: +e.currentTarget.value })}><span>12 s</span></label>{/if}
    <Switch title="Even volume" sub={'Quiet and loud recordings play at the same level.' + known} on={prefs.even} set={(even) => prefs.set({ even })} />
    <Switch title="Skip silence" sub={'At the start and end of a song.' + (levels && !levels.heard ? ' Works once the server has listened to your songs.' : '')} on={prefs.skip} set={(skip) => prefs.set({ skip })} />
  </div></section>
  <section class="sec"><h2>Quality in this browser</h2><p class="small soft" style="margin-top:-8px">{offered?.length === 1 && offered[0] === 'original' ? 'This server does not offer smaller files.' : 'From the next song on. Your phone has its own choice, for Wi-Fi and for mobile data.'}</p>
    <div role="radiogroup" aria-label="Quality in this browser">{#each qualities.filter(([k]) => (offered ?? ['original']).includes(k)) as [k, t, sub, size] (k)}<label class="set q"><input type="radio" name="quality" checked={quality === k} onchange={() => prefs.set({ quality: k })}><span class="t"><b>{t}</b><span class="small soft">{sub}</span></span><span class="small size">{size}</span></label>{/each}</div></section>
  <section class="sec"><h2>Queue</h2><div>
    <Switch title="Shuffle artists apart" sub="The same artist does not play twice in a row, when there are enough others" on={prefs.apart} set={(apart) => prefs.set({ apart })} />
    <div class="set"><span class="t"><b>Sleep timer</b><span class="small soft">{player.sleep === null ? 'Fades out, then stops' : sleepText()}</span></span><button type="button" class="f" aria-haspopup="menu" onclick={(e) => over.open(e, sleepMenu())}>{player.sleep === null ? 'Set' : 'Change'}</button></div></div></section>
  <section class="sec"><h2>Keyboard</h2><div>{#each [['/', 'Search from any page'], ['Space', 'Play or pause'], ['Shift + →', 'Next song'], ['Shift + ←', 'Previous song'], ['L', 'Lyrics']] as [k, t]}<div class="set" style="min-height:52px"><span style="flex:1">{t}</span><kbd>{k}</kbd></div>{/each}</div></section>
  <section class="sec"><h2>Lyrics</h2><div><div class="set first"><span class="t"><b>Words in other scripts</b><span class="small soft">Hindi, Urdu, Punjabi, Tamil and many more. English letters are easier to sing from if you do not read the script. They are not a translation.</span></span></div><Choose label="Letters of the lyrics" items={[['letters', 'English letters'], ['original', 'Original'], ['both', 'Both']]} value={prefs.script} pick={(script) => prefs.set({ script })} /></div></section>
</div>

<style>
  .t { flex: 1; min-width: 0; display: flex; flex-direction: column }
  b { font-size: 16px; line-height: 22px; font-weight: 500 }
  .q { cursor: pointer; gap: 14px }
  .size { color: #d0d0d0; text-align: right }
  input[type=radio] { width: 22px; height: 22px; accent-color: #fff; flex: none; margin: 0 }
  .first { min-height: 60px }
  .long { display: flex; align-items: center; gap: 14px; font-size: 14px; color: #c4c4c4; padding: 2px 0 18px; white-space: nowrap; font-variant-numeric: tabular-nums }
  .long span:first-child { min-width: 62px }
  kbd { font: 500 14px Roboto, system-ui, sans-serif; background: #1d1d1d; border-radius: 8px; padding: 6px 12px }
</style>
