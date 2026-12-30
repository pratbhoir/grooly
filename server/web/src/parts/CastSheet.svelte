<script lang="ts">
  // Where to play: this browser, or a Google Cast speaker or TV that the server found.
  import { del, get, post } from '../api'
  import type { Speaker } from '../cast.svelte'
  import { me, over, player, trying } from '../state.svelte'
  import Icon from './Icon.svelte'

  // away: this page is used from outside the home network. allowed: the speakers may be used all the same.
  type Found = { speakers: Speaker[]; looking: boolean; container: boolean; away: boolean; allowed: boolean }
  let found = $state.raw<Found | null>(null), looking = $state(true), problem = $state('')
  let adding = $state(false), address = $state(''), name = $state(''), busy = $state(false), error = $state('')
  const cast = $derived(player.cast)
  const others = $derived((found?.speakers ?? []).filter((s) => s.id !== cast.speaker?.id))

  let timer = 0, open = true
  async function look(times = 0) {
    clearTimeout(timer)
    if (!times) looking = true
    try { found = await get<Found>('/speakers'); problem = '' } catch (e) { problem = (e as Error).message }
    if (!open) return
    if (found?.looking && times < 6) timer = window.setTimeout(() => look(times + 1), 700)
    else looking = false
  }
  $effect(() => { open = true; look(); return () => { open = false; clearTimeout(timer) } })
  // When casting ends, the list may have changed: the server ends it for someone who has left home.
  let was = false
  $effect(() => { const on = cast.on; if (was && !on) look(1); was = on })

  const shown = (el: HTMLDialogElement) => { el.showModal() }
  const close = () => (over.cast = false)
  async function add(e: SubmitEvent) {
    e.preventDefault()
    busy = true
    error = ''
    try { await post('/speakers', { address, name }); adding = false; address = name = ''; await look() } catch (x) { error = (x as Error).message } finally { busy = false }
  }
  async function remove(s: Speaker) {
    if (await trying(() => del('/speakers/' + encodeURIComponent(s.id)), `${s.name} was taken off the list`)) await look()
  }
  const about = (s: Speaker) => (s.by ? `${s.by} is playing here` : s.kind === 'group' ? 'Speaker group' : s.model || (s.added ? 'Added by address' : 'Speaker'))
</script>

<dialog use:shown onclose={close} onclick={(e) => { if (e.target === e.currentTarget) close() }} aria-label="Play on">
  <div class="sheet">
    <div class="head"><h2>Play on</h2><button type="button" class="i" style="width:44px;height:44px" aria-label="Close" onclick={close}><Icon name="x" /></button></div>

    {#if cast.speaker}
      <section class="now" aria-live="polite">
        <div class="who"><Icon name={cast.speaker.kind} size={28} /><div class="words"><b class="cut">{cast.speaker.name}</b><span class="small soft">{cast.state === 'connecting' ? 'Connecting…' : player.waiting ? 'Loading the song…' : player.playing ? 'Playing' : 'Paused'}</span></div></div>
        {#if cast.state === 'on'}
          {#if cast.fixed}<p class="small soft">Change the volume on the device itself.</p>
          {:else}<div class="loud"><button type="button" class="i" style="width:44px;height:44px" aria-label={cast.volume ? 'Mute' : 'Sound on'} onclick={() => cast.mute()}><Icon name={cast.volume ? 'vol' : 'vol0'} size={22} /></button><input type="range" aria-label="Volume of {cast.speaker.name}" min="0" max="1" step="0.02" value={cast.volume} style="--at:{cast.volume * 100}%" oninput={(e) => cast.setVolume(+e.currentTarget.value)}><span class="small">{Math.round(cast.volume * 100)}%</span></div>{/if}
        {/if}
        <button type="button" class="p" onclick={() => player.stopCasting()}>Stop casting</button>
      </section>
    {:else if !player.song}
      <p class="soft note">Play a song first, then choose a speaker.</p>
    {/if}

    {#if found?.away && found.allowed}<p class="away" role="note">You are away from home. These speakers are where your Grooly server is, not near you.</p>{/if}

    <ul>
      <li><button type="button" class="pick" aria-current={!cast.on} onclick={() => (cast.on ? player.stopCasting() : close())}><Icon name="web" size={24} /><span class="words"><span>This browser</span></span>{#if !cast.on}<Icon name="check" size={20} />{/if}</button></li>
      {#each others as s (s.id)}
        <li><button type="button" class="pick" disabled={!player.song} onclick={() => player.castTo(s)}><Icon name={s.kind} size={24} /><span class="words"><span class="cut">{s.name}</span><span class="cut small soft">{about(s)}</span></span></button>{#if s.added && me.owner}<button type="button" class="i" style="width:44px;height:44px" aria-label="Take {s.name} off the list" onclick={() => remove(s)}><Icon name="trash" size={20} /></button>{/if}</li>
      {/each}
    </ul>

    {#if problem}<p class="err" role="alert">{problem}</p>{/if}
    {#if looking}<p class="small soft note" role="status"><i class="spin" aria-hidden="true"></i>Looking for speakers…</p>
    {:else if found && !found.allowed}
      <div class="away" role="note">
        <p>You are not on the home network, so the speakers there are not shown. The owner can allow it under This server.</p>
        <p class="soft">If you are at home, open Grooly by its home address, such as http://192.168.1.20:1971. To play on speakers near you, use the Grooly phone app.</p>
      </div>
      <div class="row"><button type="button" class="p" onclick={() => look()}>Try again</button></div>
    {:else}
      {#if found && !found.speakers.length}
        <p class="soft note">No speakers found. Google Cast speakers and TVs show up here when they are on the same network as the Grooly server. Bluetooth speakers are paired in your computer's settings instead.</p>
        {#if found.container && me.owner}<p class="small soft note">Grooly runs in a container, which usually cannot search the network. Add a speaker by its address, or run the container with host networking.</p>{/if}
      {/if}
      <div class="row"><button type="button" class="p" onclick={() => look()}>Search again</button>{#if me.owner && !adding}<button type="button" class="p" onclick={() => (adding = true)}><Icon name="plus" size={20} />Add by address</button>{/if}</div>
    {/if}

    {#if adding}
      <form onsubmit={add}>
        <p class="small soft">For a speaker that is not found by itself. Its address is in the Google Home app, under the device's information, or in your router's list of devices.</p>
        <label>Address<input class="in" bind:value={address} placeholder="192.168.1.30" autocomplete="off" required></label>
        <label>Name (optional)<input class="in" bind:value={name} placeholder="Kitchen" maxlength="60" autocomplete="off"></label>
        {#if error}<p class="err" role="alert">{error}</p>{/if}
        <div class="row" style="justify-content:flex-end"><button type="button" class="p" onclick={() => { adding = false; error = '' }}>Cancel</button><button class="p solid" disabled={busy}>{busy ? 'Trying it…' : 'Add'}</button></div>
      </form>
    {/if}
  </div>
</dialog>

<style>
  dialog, dialog :global(*) { box-sizing: border-box }
  dialog { border: 1px solid rgba(255,255,255,.12); border-radius: 22px; background: #1d1d1d; color: #fff; padding: 0; width: min(440px, calc(100vw - 32px)); max-height: calc(100dvh - 48px); overflow: auto; font-family: Roboto, system-ui, sans-serif }
  dialog::backdrop { background: rgba(0,0,0,.65) }
  .sheet { display: flex; flex-direction: column; gap: 14px; padding: 20px }
  .head h2 { margin: 0 }
  .row { flex-wrap: wrap }
  .now { display: flex; flex-direction: column; align-items: flex-start; gap: 12px; padding: 16px; border-radius: 14px; background: rgba(255,255,255,.08) }
  .who { display: flex; align-items: center; gap: 14px; max-width: 100% }
  .words { display: flex; flex-direction: column; min-width: 0; flex: 1; text-align: start }
  .loud { display: flex; align-items: center; gap: 8px; width: 100% }
  .loud input { flex: 1; min-width: 0 }
  .loud span { width: 42px; text-align: end; font-variant-numeric: tabular-nums }
  ul { list-style: none; margin: 0; padding: 0 }
  li { display: flex; align-items: center; gap: 4px }
  .pick { flex: 1; min-width: 0; display: flex; align-items: center; gap: 16px; min-height: 58px; padding: 6px 10px; border: 0; border-radius: 12px; background: none; color: #fff; font: 500 15px/21px Roboto, system-ui, sans-serif; cursor: pointer }
  .pick:hover { background: rgba(255,255,255,.08) }
  .pick:disabled { cursor: default; opacity: .5 }
  .pick[aria-current=true] { background: rgba(255,255,255,.1) }
  .note { line-height: 22px; display: flex; gap: 10px; align-items: center }
  .away { display: flex; flex-direction: column; gap: 8px; margin: 0; padding: 12px 14px; border-radius: 12px; border: 1px solid rgba(255,255,255,.16); font-size: 14px; line-height: 20px }
  .away p { margin: 0 }
  .spin { width: 16px; height: 16px; border-radius: 50%; border: 2px solid rgba(255,255,255,.25); border-top-color: #fff; animation: spin .8s linear infinite; flex: none }
  @keyframes spin { to { rotate: 360deg } }
  form { display: flex; flex-direction: column; gap: 12px; padding-top: 12px; border-top: 1px solid rgba(255,255,255,.12) }
  label { display: flex; flex-direction: column; gap: 6px; font-size: 14px }
</style>
