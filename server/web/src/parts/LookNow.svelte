<script lang="ts">
  // Looking through the music folders for new songs: when it was done last, what it found, and doing it now.
  import { get, many, post, type Scan } from '../api'
  import { trying } from '../state.svelte'
  import { when } from '../requests'
  import Icon from './Icon.svelte'
  let { begun, done, problems = false }: { begun?: () => void; done?: () => void; problems?: boolean } = $props()
  let s = $state.raw<Scan | null>(null), ran = false
  function take(v: Scan) { s = v; if (ran && !v.running) done?.(); ran = v.running }
  const load = () => get<Scan>('/scan').then(take).catch(() => {})
  load()
  const running = $derived(!!s?.running)
  $effect(() => { const t = setInterval(load, running ? 1200 : 15000); return () => clearInterval(t) })
  async function now() { const v = await trying(() => post<Scan>('/scan')); if (v) { ran = true; s = { ...v, running: true }; begun?.(); setTimeout(load, 400) } }
  const found = (v: Scan) => (v.new + v.changed + v.missing ? [v.new ? `${v.new.toLocaleString('en')} new` : '', v.changed ? `${v.changed.toLocaleString('en')} changed` : '', v.missing ? `${v.missing.toLocaleString('en')} missing` : ''].filter(Boolean).join(', ') : 'Nothing had changed')
</script>

{#if s}<section class="panel look" aria-label="Look for new music"><Icon name="track" size={28} />
  <div class="text"><b>{running ? 'Looking for new music' : 'Look for new music'}</b><p class="small soft" role="status">{running ? (s.all ? `${s.done.toLocaleString('en')} of ${many(s.all, 'file')}` : 'Finding files…') : s.at ? `Last time: ${when(s.at)}. ${found(s)}. Grooly also looks every hour.` : 'Grooly also looks by itself every hour.'}</p>
    {#if running}<span class="track" aria-hidden="true"><span class:busy={!s.all} style="width:{s.all ? Math.max(2, (100 * s.done) / s.all) : 100}%"></span></span>{/if}</div>
  {#if !running}<button type="button" class="p solid" onclick={now}>Look now</button>{/if}
  {#if problems && !running && s.problems?.length}<details><summary>{many(s.problems.length, 'problem')} in the last look</summary><ul class="small soft">{#each s.problems as p}<li>{p}</li>{/each}</ul></details>{/if}
</section>{/if}

<style>
  .look { display: flex; align-items: center; gap: 14px 18px; flex-wrap: wrap }
  .text { flex: 1 1 260px; min-width: 0 }
  b { font-size: 16px; line-height: 22px; font-weight: 500 }
  .track { display: block; height: 6px; border-radius: 3px; background: rgba(255,255,255,.16); overflow: hidden; margin-top: 10px }
  .track span { display: block; height: 100%; background: #fff; transition: width .4s }
  .busy { animation: breathe 1.2s ease-in-out infinite alternate }
  @keyframes breathe { from { opacity: .2 } to { opacity: .8 } }
  @media (prefers-reduced-motion: reduce) { .busy { animation: none } }
  .p { padding: 0 22px }
  details { width: 100% }
  summary { cursor: pointer; font-weight: 500; min-height: 32px }
  details ul { margin: 6px 0 0; padding-left: 20px; overflow-wrap: anywhere; max-height: 320px; overflow: auto }
</style>
