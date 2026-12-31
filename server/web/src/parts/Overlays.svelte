<script lang="ts">
  import { many, post } from '../api'
  import { me, notes, over, trying } from '../state.svelte'
  import Icon from './Icon.svelte'
  import CastSheet from './CastSheet.svelte'
  import SongDetails from './SongDetails.svelte'
  import EditSong from './EditSong.svelte'
  import EditSongs from './EditSongs.svelte'
  import FindSong from './FindSong.svelte'
  import Update from './Update.svelte'
  import Join from './Join.svelte'
  import CleanUp from './CleanUp.svelte'
  import Quick from './Quick.svelte'
  import PickCover from './PickCover.svelte'
  import PickFace from './PickFace.svelte'
  import Mosaic from './Mosaic.svelte'
  import Who from './Who.svelte'

  const close = (focus = true) => { const f = over.menu?.from; over.menu = null; if (focus) f?.focus() }
  function placed(el: HTMLElement) {
    const m = over.menu!, w = el.offsetWidth, h = el.offsetHeight
    el.style.left = Math.max(8, Math.min(m.x - w, innerWidth - w - 8)) + 'px'
    el.style.top = Math.max(8, m.y + h > innerHeight - 8 ? m.y - h - 56 : m.y) + 'px';
    (el.querySelector('button') as HTMLElement)?.focus({ preventScroll: true })
  }
  function keys(e: KeyboardEvent) {
    const l = [...(e.currentTarget as HTMLElement).querySelectorAll('button')], i = l.indexOf(document.activeElement as HTMLButtonElement)
    if (e.key === 'ArrowDown') l[(i + 1) % l.length].focus()
    else if (e.key === 'ArrowUp') l[(i - 1 + l.length) % l.length].focus()
    else if (e.key === 'Escape' || e.key === 'Tab') close()
    else return
    e.preventDefault()
  }
  const shown = (el: HTMLDialogElement) => { el.showModal() }
  let value = $state(''), error = $state(''), busy = $state(false)
  $effect(() => { value = over.ask?.value ?? ''; error = '' })
  async function answer(e: SubmitEvent) {
    e.preventDefault()
    const a = over.ask!
    busy = true
    try { await a.run(value); if (over.ask === a) over.ask = null } catch (x) { error = (x as Error).message } finally { busy = false }
  }
  let name = $state('')
  async function put(id: string, to: string) {
    const songs = over.adding!
    if (await trying(() => post(`/playlists/${id}/songs`, { songs }).then(() => true), `Added to ${to}`)) { over.adding = null; me.refresh() }
  }
  async function fresh(e: SubmitEvent) {
    e.preventDefault()
    const n = name
    if (await trying(() => post('/playlists', { name: n, songs: over.adding }), `Made ${n}`)) { over.adding = null; name = ''; me.refresh() }
  }
</script>

{#if over.menu}
  <!-- svelte-ignore a11y_click_events_have_key_events, a11y_no_static_element_interactions -->
  <div class="veil" onclick={() => close(false)}></div>
  <div class="menu" role="menu" tabindex="-1" onkeydown={keys} use:placed>
    {#if over.menu.who}{@const u = over.menu.who}<div class="who"><Who name={u.name} size={44} /><span style="min-width:0"><b class="cut">{u.name}</b><span class="small soft">{{ owner: 'Server owner', member: 'Member', child: 'Child', guest: 'Guest' }[u.role]}</span></span></div><hr>{/if}
    {#each over.menu.items as c, i}{#if c.line && i}<hr>{/if}<button type="button" role="menuitem" onclick={() => { close(); c.run() }}><Icon name={c.icon} size={22} /><span style="flex:1">{c.label}{#if c.sub}<span class="sub">{c.sub}</span>{/if}</span>{#if c.on}<Icon name="check" size={20} />{/if}</button>{/each}
  </div>
{/if}

{#if over.ask}
  {@const a = over.ask}
  <dialog use:shown onclose={() => (over.ask = null)} aria-label={a.title}>
    <form onsubmit={answer}>
      <h2>{a.title}</h2>
      {#if a.text}<p class="soft" style="line-height:24px">{a.text}</p>{/if}
      {#if a.field}<label>{a.field}<input class="in" type={a.secret ? 'password' : 'text'} autocomplete={a.secret ? 'new-password' : 'off'} bind:value></label>{/if}
      {#if error}<p class="err" role="alert">{error}</p>{/if}
      <div class="row" style="justify-content:flex-end"><button type="button" class="p" onclick={() => (over.ask = null)}>Cancel</button><button class="p solid" disabled={busy}>{a.button}</button></div>
    </form>
  </dialog>
{/if}

{#if over.art}<PickCover />{/if}
{#if over.face}<PickFace />{/if}
{#if over.join}<Join />{/if}
{#if over.quick}<Quick />{/if}
{#if over.cast}<CastSheet />{/if}
{#if over.details}<SongDetails />{/if}
{#if over.edit}{#if over.edit.length === 1}<EditSong />{:else}<EditSongs />{/if}{/if}
{#if over.update}<Update />{/if}
{#if over.find}<FindSong />{/if}
{#if over.clean}<CleanUp />{/if}

{#if over.adding}
  <dialog use:shown onclose={() => (over.adding = null)} aria-label="Add to a playlist">
    <div class="head"><div><h2>Add to a playlist</h2>{#if over.adding.length > 1}<p class="small soft">{many(over.adding.length, 'song')}</p>{/if}</div><button type="button" class="i" style="width:44px;height:44px" aria-label="Close" onclick={() => (over.adding = null)}><Icon name="x" /></button></div>
    <form onsubmit={fresh} class="row" style="flex-wrap:nowrap;margin:12px 0"><label style="flex:1;min-width:0"><span class="hid">Name of a new playlist</span><input class="in" placeholder="New playlist" bind:value={name}></label><button class="p solid" disabled={!name.trim()}>Make</button></form>
    <ul class="list" style="max-height:46vh;overflow:auto">
      {#each me.playlists as p (p.id)}<li><button type="button" class="r pick" onclick={() => put(p.id, p.name)}><Mosaic covers={p.covers} /><span style="min-width:0"><span class="cut" style="display:block;font-weight:500">{p.name}</span><span class="small soft">{many(p.songs, 'song')}</span></span></button></li>{/each}
    </ul>
  </dialog>
{/if}

<div class="notes" role="status">{#each notes.list as n (n.id)}<div>{n.text}{#if n.act}<button type="button" class="f" onclick={n.act.run}>{n.act.label}</button>{/if}</div>{/each}</div>

<style>
  .veil { position: fixed; inset: 0; z-index: 20 }
  .menu { position: fixed; z-index: 21; background: #282828; border: 1px solid rgba(255,255,255,.12); border-radius: 14px; padding: 6px; min-width: 224px; max-height: calc(100dvh - 16px); overflow: auto; box-sizing: border-box; box-shadow: 0 18px 50px rgba(0,0,0,.6) }
  hr { border: 0; height: 1px; background: rgba(255,255,255,.12); margin: 6px 8px }
  .menu button { display: flex; align-items: center; gap: 14px; width: 100%; min-height: 44px; padding: 0 14px; border: 0; background: none; color: #fff; font: 500 15px Roboto, system-ui, sans-serif; border-radius: 9px; cursor: pointer; text-align: left }
  .who { display: flex; align-items: center; gap: 14px; padding: 10px 12px 8px; max-width: 300px }
  .who b { display: block; font: 700 16px/22px Roboto, system-ui, sans-serif }
  .who .small { font-family: Roboto, system-ui, sans-serif }
  .menu .sub { display: block; font-weight: 400; font-size: 13px; line-height: 18px; color: #b3b3b3; max-width: 280px }
  .menu button:has(.sub) { padding: 9px 14px }
  .menu button:hover, .menu button:focus-visible { background: rgba(255,255,255,.12) }
  dialog { border: 1px solid rgba(255,255,255,.12); border-radius: 22px; background: #1d1d1d; color: #fff; padding: 24px; width: min(460px, calc(100vw - 32px)); font-family: Roboto, system-ui, sans-serif }
  dialog::backdrop { background: rgba(0,0,0,.65) }
  dialog form { display: flex; flex-direction: column; gap: 18px }
  dialog form.row { flex-direction: row; gap: 10px }
  label { display: flex; flex-direction: column; gap: 8px; font-size: 15px; font-weight: 500 }
  .pick { width: 100%; border: 0; background: none; color: #fff; font: 400 15px Roboto, system-ui, sans-serif; text-align: left; cursor: pointer }
  .notes { position: fixed; left: 50%; bottom: 124px; transform: translateX(-50%); z-index: 30; display: flex; flex-direction: column; gap: 8px; width: max-content; max-width: calc(100vw - 32px) }
  .notes div { background: #fff; color: #0f0f0f; border-radius: 12px; padding: 13px 18px; font: 500 15px/21px Roboto, system-ui, sans-serif; box-shadow: 0 12px 40px rgba(0,0,0,.5); display: flex; align-items: center; gap: 14px }
  .notes .f { background: #0f0f0f }
  @media (max-width: 760px) { .notes { bottom: 184px } }
</style>
