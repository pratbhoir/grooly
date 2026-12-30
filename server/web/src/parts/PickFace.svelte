<script lang="ts">
  // The owner chooses an artist's picture: a file, or a free one found online.
  import { del, get, put } from '../api'
  import { notes, over } from '../state.svelte'
  import Face from './Face.svelte'
  import Icon from './Icon.svelte'
  type Found = { id: string; name: string; about: string }
  const a = over.face!
  let name = $state(a.name), list = $state.raw<Found[] | null>(null), gone = $state<string[]>([]), busy = $state(''), error = $state('')
  const left = $derived((list ?? []).filter((x) => !gone.includes(x.id)))
  const shown = (el: HTMLDialogElement) => { el.showModal() }
  async function work(what: string, f: () => Promise<unknown>, done = '') {
    busy = what
    error = ''
    try { await f(); if (done) { over.face = null; over.pictured++; notes.say(done) } } catch (e) { error = (e as Error).message } finally { busy = '' }
  }
  const look = (e: SubmitEvent) => { e.preventDefault(); work('look', async () => { gone = []; list = await get<Found[]>('/faces?name=' + encodeURIComponent(name)) }) }
  const send = (f?: File) => f && work('send', async () => {
    const r = await fetch(`/api/v1/artists/${a.id}/picture`, { method: 'PUT', body: f }).catch(() => { throw new Error('Grooly cannot reach the server.') })
    if (!r.ok) throw new Error((await r.json().catch(() => null))?.error ?? 'Something went wrong.')
  }, 'Picture changed')
</script>

<dialog use:shown onclose={() => (over.face = null)} aria-label="Picture of {a.name}">
  <div class="head"><h2>Picture</h2><button type="button" class="i" style="width:44px;height:44px" aria-label="Close" onclick={() => (over.face = null)}><Icon name="x" /></button></div>
  <div class="row" style="gap:18px"><Face of={a} size={96} lazy={false} /><b style="flex:1;min-width:160px;overflow-wrap:anywhere">{a.name}</b></div>
  <div class="row" style="gap:10px"><label class="p">{busy === 'send' ? 'Saving…' : 'Choose a picture'}<input class="hid" type="file" accept="image/jpeg,image/png,image/gif,image/webp" disabled={!!busy} onchange={(e) => send(e.currentTarget.files?.[0])}></label>
    {#if a.picture}<button type="button" class="p" disabled={!!busy} onclick={() => work('off', () => del(`/artists/${a.id}/picture`), 'Picture removed')}>Remove this picture</button>{/if}</div>
  <form onsubmit={look}><h3>Or find a free one online</h3>
    <div class="ask"><label>Artist<input class="in" required maxlength="200" bind:value={name}></label><button class="p solid" disabled={!!busy}>{busy === 'look' ? 'Looking…' : 'Look'}</button></div>
    <p class="small soft">Only this name is sent, to musicbrainz.org. Pictures come from Wikimedia Commons with the photographer’s name. Your music files are not changed.</p></form>
  {#if error}<p class="err" role="alert">{error}</p>{/if}
  {#if list}{#if left.length}<ul>{#each left as x (x.id)}<li><button type="button" disabled={!!busy} onclick={() => work(x.id, () => put(`/artists/${a.id}/picture?from=${x.id}`), 'Picture changed')}><img src="/api/v1/faces/{x.id}" alt="" onerror={() => (gone = [...gone, x.id])}><span class="t cut2">{busy === x.id ? 'Saving…' : x.name}</span><span class="small soft cut2">{x.about}</span></button></li>{/each}</ul><p class="small soft" role="status">Pictures appear one after another. Artists without a free picture disappear from this list.</p>{:else}<p class="soft" role="status">No free picture found. You can still choose a file.</p>{/if}{/if}
</dialog>

<style>
  dialog, dialog :global(*) { box-sizing: border-box }
  dialog { border: 1px solid rgba(255,255,255,.12); border-radius: 22px; background: #1d1d1d; color: #fff; padding: 24px; width: min(720px, calc(100vw - 32px)); max-height: calc(100dvh - 48px); overflow: auto; font-family: Roboto, system-ui, sans-serif }
  dialog[open] { display: flex; flex-direction: column; gap: 20px }
  dialog::backdrop { background: rgba(0,0,0,.65) }
  form { display: flex; flex-direction: column; gap: 12px; border-top: 1px solid rgba(255,255,255,.12); padding-top: 18px }
  h3 { font-size: 17px; line-height: 24px; font-weight: 500 }
  b { font-size: 19px; line-height: 26px; font-weight: 500 }
  .ask { display: flex; gap: 12px; align-items: end }
  .ask label { display: flex; flex-direction: column; gap: 8px; font-size: 15px; font-weight: 500; flex: 1; min-width: 0 }
  label.p { position: relative; padding: 0 22px }
  label.p:focus-within { outline: 2px solid #fff; outline-offset: 3px }
  .p { padding: 0 22px }
  ul { list-style: none; margin: 0; padding: 0; display: grid; grid-template-columns: repeat(auto-fill, minmax(120px, 1fr)); gap: 18px }
  li button { all: unset; display: flex; flex-direction: column; text-align: center; cursor: pointer; width: 100%; border-radius: 10px }
  li button:focus-visible { outline: 2px solid #fff; outline-offset: 4px }
  li button:hover img { opacity: .75 }
  li button:disabled { opacity: .5; cursor: default }
  img { width: 100%; aspect-ratio: 1; object-fit: cover; border-radius: 50%; background: #2c2c2c; margin-bottom: 10px }
  .t { font-size: 15px; line-height: 20px; font-weight: 500 }
  .cut2 { display: -webkit-box; -webkit-line-clamp: 2; line-clamp: 2; -webkit-box-orient: vertical; overflow: hidden; overflow-wrap: anywhere }
</style>
