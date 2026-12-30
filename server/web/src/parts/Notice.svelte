<script lang="ts">
  // What the owner should know on the home page: music being read, details being looked up, or something to decide.
  import { get } from '../api'
  import { over } from '../state.svelte'
  import Icon from './Icon.svelte'
  import Reading from './Reading.svelte'

  let { read }: { read: () => void } = $props() // called when a scan has finished
  type Run = { running: boolean; done: number; all: number }
  type V = { scan: Run; details?: Run; tidy: string; onlineDetails?: boolean; review?: number }
  let v = $state.raw<V | null>(null), ran = false
  let timer: ReturnType<typeof setTimeout> | undefined
  async function load() {
    clearTimeout(timer)
    v = await get<V>('/server').catch(() => v)
    if (ran && !v?.scan.running) read()
    ran = !!v?.scan.running
    if (ran || v?.details?.running) timer = setTimeout(load, ran ? 2000 : 4000)
  }
  $effect(() => { over.edited; load(); return () => clearTimeout(timer) })
  const looking = $derived(!v?.scan.running && v?.details?.running ? v.details : null)
  const review = $derived(v?.review ?? 0)
</script>

{#if v?.scan.running}
  <Reading done={v.scan.done} all={v.scan.all} online={!!v.onlineDetails} tidy={v.tidy === 'on'} link />
{:else if looking}
  <a class="panel tell" href="/server?tab=Tidy&of=songs{review ? '&view=review' : ''}">
    <span class="spin" aria-hidden="true"></span>
    <span class="text"><b>Finding details online</b><span class="small soft">{looking.done.toLocaleString('en')} of {looking.all.toLocaleString('en')} songs{review ? ` · ${review.toLocaleString('en')} to check, you can start now` : ''}</span>
      <span class="track" aria-hidden="true"><span style="width:{looking.all ? (100 * looking.done) / looking.all : 0}%"></span></span></span>
    <Icon name="fwd" size={20} />
  </a>
{:else if review}
  <a class="panel tell" href="/server?tab=Tidy&of=songs&view=review"><Icon name="check" /><span class="text"><b>{review.toLocaleString('en')} {review === 1 ? 'song match needs' : 'song matches need'} your eye</b><span class="small soft">Listen, compare and choose.</span></span><Icon name="fwd" size={20} /></a>
{/if}
{#if v && !v.scan.running && v.tidy === 'ask'}
  <a class="panel tell" href="/server?tab=Tidy&of=songs"><Icon name="edit" /><span class="text"><b>Tidy up your song names</b><span class="small soft">Grooly can take website names and other junk out. Nothing changes until you say so.</span></span><Icon name="fwd" size={20} /></a>
{/if}

<style>
  .tell { display: flex; align-items: center; gap: 14px; text-decoration: none; color: #fff; padding: 16px 20px }
  .text { flex: 1; min-width: 0 }
  b, .small { display: block }
  b { font-weight: 500 }
  .spin { width: 20px; height: 20px; flex: none; border-radius: 50%; border: 2px solid rgba(255,255,255,.2); border-top-color: #fff; animation: turn .9s linear infinite }
  @keyframes turn { to { transform: rotate(360deg) } }
  .track { display: block; height: 4px; border-radius: 2px; background: rgba(255,255,255,.16); overflow: hidden; margin-top: 8px }
  .track span { display: block; height: 100%; background: #fff; transition: width .4s }
  @media (prefers-reduced-motion: reduce) { .spin { animation: none } }
</style>
