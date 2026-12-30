<script lang="ts">
  // What the owner should know on the home page: music being read, details being looked up, or something to decide.
  import { del, get, post } from '../api'
  import { notes, over, router, trying, type Choice } from '../state.svelte'
  import { hideNotice, stopLooking } from '../passing'
  import Icon from './Icon.svelte'
  import Reading from './Reading.svelte'

  let { read }: { read: () => void } = $props() // called when a scan has finished
  type Run = { running: boolean; done: number; all: number }
  type V = { scan: Run; details?: Run; tidy: string; onlineDetails?: boolean; review?: number; reviewHidden?: boolean; detailsHidden?: boolean }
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
  const page = '/server?tab=Tidy&of=songs', going = page + '&view=review'
  const more: Choice[] = [
    { icon: 'x', label: 'Hide until there are new matches', sub: 'On every device. Nothing is thrown away.', run: () => hideNotice(false) },
    { icon: 'broom', label: 'Clean up suggestions…', sub: 'Skip the doubtful ones, a folder, or all.', run: () => (over.clean = true) },
    { icon: 'web', label: 'Stop looking online', sub: 'No more lookups or notices until you switch it on.', run: stopLooking },
  ]
  let busy = $state(false)
  async function pause() {
    busy = true
    if (await trying(() => del('/found/run'))) notes.say('Paused. What is found is kept.', { label: 'Carry on', run: async () => { await trying(() => post('/found/run')); load() } })
    await load()
    busy = false
  }
</script>

{#if v?.scan.running}
  <Reading done={v.scan.done} all={v.scan.all} online={!!v.onlineDetails} tidy={v.tidy === 'on'} link />
{:else if looking}
  {#if !v?.detailsHidden}
    <section class="panel tell" aria-label="Finding details">
      <span class="spin" aria-hidden="true"></span>
      <a class="text" href={review ? going : page}><b>Finding details online</b><span class="small soft">{looking.done.toLocaleString('en')} of {looking.all.toLocaleString('en')} songs{review ? ` · ${review.toLocaleString('en')} to check` : ''}</span>
        <span class="track" aria-hidden="true"><span style="width:{looking.all ? (100 * looking.done) / looking.all : 0}%"></span></span></a>
      <span class="do"><button type="button" class="f" disabled={busy} onclick={pause}>Pause</button></span>
      <button type="button" class="i shut" aria-label="Hide this until it finishes" title="Hide this until it finishes" onclick={() => hideNotice(true)}><Icon name="x" size={20} /></button>
    </section>
  {/if}
{:else if review && v?.onlineDetails && !v.reviewHidden}
  <section class="panel tell" aria-label="Matches to review">
    <Icon name="check" />
    <a class="text" href={going}><b>{review.toLocaleString('en')} {review === 1 ? 'song match needs' : 'song matches need'} your eye</b><span class="small soft">Listen, compare and choose.</span></a>
    <span class="do"><button type="button" class="f solid" onclick={() => router.go(going)}>Review</button>
      <button type="button" class="i dots" aria-label="More for this notice" aria-haspopup="menu" onclick={(e) => over.open(e, more)}><Icon name="more" size={20} /></button></span>
    <button type="button" class="i shut" aria-label="Hide until there are new matches" title="Hide until there are new matches" onclick={() => hideNotice(false)}><Icon name="x" size={20} /></button>
  </section>
{/if}
{#if v && !v.scan.running && v.tidy === 'ask'}
  <a class="panel tell" href="/server?tab=Tidy&of=songs"><Icon name="edit" /><span class="text"><b>Tidy up your song names</b><span class="small soft">Grooly can take website names and other junk out. Nothing changes until you say so.</span></span><Icon name="fwd" size={20} /></a>
{/if}

<style>
  .tell { display: flex; align-items: center; gap: 14px; text-decoration: none; color: #fff; padding: 16px 20px }
  section.tell { padding: 12px 10px 12px 20px }
  .text { flex: 1; min-width: 0; color: #fff; text-decoration: none; border-radius: 6px }
  .do { display: flex; align-items: center; gap: 6px; flex: none }
  .shut, .dots { width: 44px; height: 44px }
  @media (max-width: 760px) {
    section.tell { flex-wrap: wrap; row-gap: 10px; padding: 12px 8px 14px 16px }
    section.tell .text { flex: 1 1 0 }
    section.tell .do { order: 1; flex: 1 0 100% }
    section.tell .do .f { flex: 1 }
  }
  b, .small { display: block }
  b { font-weight: 500 }
  .spin { width: 20px; height: 20px; flex: none; border-radius: 50%; border: 2px solid rgba(255,255,255,.2); border-top-color: #fff; animation: turn .9s linear infinite }
  @keyframes turn { to { transform: rotate(360deg) } }
  .track { display: block; height: 4px; border-radius: 2px; background: rgba(255,255,255,.16); overflow: hidden; margin-top: 8px }
  .track span { display: block; height: 100%; background: #fff; transition: width .4s }
  @media (prefers-reduced-motion: reduce) { .spin { animation: none } }
</style>
