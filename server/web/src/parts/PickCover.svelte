<script lang="ts">
  // The owner chooses an album's cover: a file, or one found online.
  import { del, get, put } from '../api'
  import { changed, notes, over } from '../state.svelte'
  import Cover from './Cover.svelte'
  import Icon from './Icon.svelte'
  type Found = { id: string; title: string; artist: string; year: number; kind: string }
  const a = over.art!
  let name = $state(a.name.replace(/\([^()]*\)|\[[^\[\]]*\]/g, '').trim() || a.name), artist = $state(/^various artists$/i.test(a.artist) ? '' : a.artist)
  let list = $state.raw<Found[] | null>(null), busy = $state(''), error = $state(''), gone = $state<string[]>([])
  let source = $state('')
  get<{ source: string }>(`/albums/${a.id}/art`).then((r) => (source = r.source)).catch(() => {})
  const shown = (el: HTMLDialogElement) => { el.showModal() }
  const left = $derived((list ?? []).filter((x) => !gone.includes(x.id)))
  async function work(what: string, f: () => Promise<unknown>, done = '') {
    busy = what
    error = ''
    try { await f(); if (done) { changed(a.id); over.art = null; notes.say(done) } } catch (e) { error = (e as Error).message } finally { busy = '' }
  }
  const look = (e: SubmitEvent) => { e.preventDefault(); work('look', async () => { gone = []; list = await get<Found[]>(`/covers?album=${encodeURIComponent(name)}&artist=${encodeURIComponent(artist)}`) }) }
  const send = (f?: File) => f && work('send', async () => {
    const r = await fetch(`/api/v1/albums/${a.id}/cover`, { method: 'PUT', body: f }).catch(() => { throw new Error('Grooly cannot reach the server.') })
    if (!r.ok) throw new Error((await r.json().catch(() => null))?.error ?? 'Something went wrong.')
  }, 'Cover changed')
</script>

<dialog use:shown onclose={() => (over.art = null)} aria-label="Cover of {a.name}">
  <div class="head"><h2>Cover</h2><button type="button" class="i" style="width:44px;height:44px" aria-label="Close" onclick={() => (over.art = null)}><Icon name="x" /></button></div>
  <div class="row" style="gap:18px"><Cover id={a.id} size={96} r={8} lazy={false} /><span style="flex:1;min-width:180px"><b class="cut2">{a.name}</b><span class="small soft" style="display:block">{a.artist}</span></span></div>
  <div class="row" style="gap:10px"><label class="p">{busy === 'send' ? 'Saving…' : 'Choose a picture'}<input class="hid" type="file" accept="image/jpeg,image/png,image/gif,image/webp" disabled={!!busy} onchange={(e) => send(e.currentTarget.files?.[0])}></label>
    {#if source === 'online' || source === 'owner'}<button type="button" class="p" disabled={!!busy} onclick={() => work('off', () => del(`/albums/${a.id}/cover`), 'Cover removed')}>Remove this cover</button>{/if}</div>
  <form onsubmit={look}><h3>Or find one online</h3>
    <div class="ask"><label>Album<input class="in" required maxlength="200" bind:value={name}></label><label>Artist<input class="in" maxlength="200" bind:value={artist}></label><button class="p solid" disabled={!!busy}>{busy === 'look' ? 'Looking…' : 'Look'}</button></div>
    <p class="small soft">Only these two names are sent, to musicbrainz.org. Your music files are not changed.</p></form>
  {#if error}<p class="err" role="alert">{error}</p>{/if}
  {#if list}{#if left.length}<ul>{#each left as x (x.id)}<li><button type="button" disabled={!!busy} onclick={() => work(x.id, () => put(`/albums/${a.id}/cover?from=${x.id}`), 'Cover changed')}><img src="/api/v1/covers/{x.id}" alt="" onerror={() => (gone = [...gone, x.id])}><span class="t cut2">{busy === x.id ? 'Saving…' : x.title}</span><span class="small soft cut2">{[x.artist, x.year || ''].filter(Boolean).join(' · ')}</span></button></li>{/each}</ul>{:else}<p class="soft" role="status">No cover found. Try a shorter name, or leave the artist empty.</p>{/if}{/if}
</dialog>

<style>
  dialog, dialog :global(*) { box-sizing: border-box }
  dialog { border: 1px solid rgba(255,255,255,.12); border-radius: 22px; background: #1d1d1d; color: #fff; padding: 24px; width: min(720px, calc(100vw - 32px)); max-height: calc(100dvh - 48px); overflow: auto; font-family: Roboto, system-ui, sans-serif }
  dialog[open] { display: flex; flex-direction: column; gap: 20px }
  dialog::backdrop { background: rgba(0,0,0,.65) }
  form { display: flex; flex-direction: column; gap: 12px; border-top: 1px solid rgba(255,255,255,.12); padding-top: 18px }
  h3 { font-size: 17px; line-height: 24px; font-weight: 500 }
  b { font-size: 17px; line-height: 23px; font-weight: 500 }
  .ask { display: grid; grid-template-columns: minmax(0, 1fr) minmax(0, 1fr) auto; gap: 12px; align-items: end }
  .ask label { display: flex; flex-direction: column; gap: 8px; font-size: 15px; font-weight: 500 }
  label.p { position: relative; padding: 0 22px }
  label.p:focus-within { outline: 2px solid #fff; outline-offset: 3px }
  .p { padding: 0 22px }
  ul { list-style: none; margin: 0; padding: 0; display: grid; grid-template-columns: repeat(auto-fill, minmax(130px, 1fr)); gap: 18px }
  li button { all: unset; display: flex; flex-direction: column; cursor: pointer; width: 100%; border-radius: 10px }
  li button:focus-visible { outline: 2px solid #fff; outline-offset: 4px }
  li button:hover img { opacity: .75 }
  li button:disabled { opacity: .5; cursor: default }
  img { width: 100%; aspect-ratio: 1; object-fit: cover; border-radius: 10px; background: #2c2c2c; margin-bottom: 10px }
  .t { font-size: 15px; line-height: 20px; font-weight: 500 }
  .cut2 { display: -webkit-box; -webkit-line-clamp: 2; line-clamp: 2; -webkit-box-orient: vertical; overflow: hidden; overflow-wrap: anywhere }
  @media (max-width: 600px) { .ask { grid-template-columns: minmax(0, 1fr) } .ask .p { justify-content: center } }
</style>
