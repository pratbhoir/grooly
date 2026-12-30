<script lang="ts">
  // What the owner should know on the home page: music being read, or names to tidy.
  import { get } from '../api'
  import { over } from '../state.svelte'
  import Icon from './Icon.svelte'

  let { read }: { read: () => void } = $props() // called when a scan has finished
  type V = { scan: { running: boolean; done: number; all: number }; tidy: string; onlineDetails?: boolean; review?: number }
  let v = $state.raw<V | null>(null), ran = false
  let timer: ReturnType<typeof setTimeout> | undefined
  async function load() {
    clearTimeout(timer)
    v = await get<V>('/server').catch(() => v)
    if (ran && !v?.scan.running) read()
    ran = !!v?.scan.running
    if (ran) timer = setTimeout(load, 2000)
  }
  $effect(() => { over.edited; load(); return () => clearTimeout(timer) })
</script>

{#if v?.scan.running}
  <a class="panel tell" href="/server?tab=Folders">
    <span style="flex:1;min-width:0" role="status"><b>{v.scan.all ? `Reading your music: ${v.scan.done.toLocaleString('en')} of ${v.scan.all.toLocaleString('en')}` : 'Looking for music'}</b><span class="small soft">Songs appear as they are read. You can play them now.</span>
      {#if v.scan.all}<span class="track"><span style="width:{(100 * v.scan.done) / v.scan.all}%"></span></span>{/if}
      <span class="stages small soft">
        <span>Finding files<i>{v.scan.all ? `${v.scan.all.toLocaleString('en')} found` : 'Now'}</i></span>
        <span>Reading{v.tidy === 'on' ? ' and tidying names' : ''}<i>{v.scan.all ? `${v.scan.done.toLocaleString('en')} of ${v.scan.all.toLocaleString('en')}` : 'Next'}</i></span>
        <span>Grouping albums<i>Finished when reading ends</i></span>
        {#if v.onlineDetails}<span>Finding details online<i>After reading</i></span>{/if}
      </span></span>
    <span class="small soft see">See progress</span>
  </a>
{:else if v?.review}
  <a class="panel tell" href="/server?tab=Tidy&of=songs"><Icon name="check" /><span style="flex:1;min-width:0"><b>{v.review.toLocaleString('en')} {v.review === 1 ? 'song match needs' : 'song matches need'} your eye</b><span class="small soft">Listen, compare and choose under Tidy up.</span></span><Icon name="fwd" size={20} /></a>
{/if}
{#if !v?.scan.running && v?.tidy === 'ask'}
  <a class="panel tell" href="/server?tab=Tidy&of=songs"><Icon name="edit" /><span style="flex:1;min-width:0"><b>Tidy up your song names</b><span class="small soft">Grooly can take website names and other junk out. Nothing changes until you say so.</span></span><Icon name="fwd" size={20} /></a>
{/if}

<style>
  .tell { display: flex; align-items: center; gap: 14px; text-decoration: none; color: #fff; padding: 16px 20px }
  b, .small { display: block }
  b { font-weight: 500 }
  .track { display: block; height: 6px; border-radius: 3px; background: rgba(255,255,255,.16); overflow: hidden; margin-top: 10px }
  .track span { display: block; height: 100%; background: #fff; transition: width .4s }
  .stages { display: flex; flex-direction: column; gap: 4px; margin-top: 12px }
  .stages span { display: flex; justify-content: space-between; gap: 12px; max-width: 520px }
  i { font-style: normal; color: #fff; text-align: right }
  .see { flex: none; align-self: flex-start }
</style>
