<script lang="ts">
  // A cover for the form of one song: a picture from this device, one found online, or the file's own.
  import { get, put } from '../api'
  import type { Edit, Pic } from '../editing'
  import { modal } from '../modal'
  import Icon from './Icon.svelte'
  type Found = { id: string; title: string; artist: string; year: number }
  let { e, album, artist, pic, close, choose, allowed }: { e: Edit; album: string; artist: string; pic: Pic | null; close: () => void; choose: (p: Pic | null, how: string) => void; allowed: () => void } = $props()
  // svelte-ignore state_referenced_locally
  let name = $state(album.replace(/\([^()]*\)|\[[^\[\]]*\]/g, '').trim() || album), by = $state(/^various artists$/i.test(artist) ? '' : artist.split(';')[0].trim())
  let list = $state.raw<Found[] | null>(null), busy = $state(''), error = $state(''), gone = $state<string[]>([]), turn = 0, title = $state<HTMLElement>()
  const left = $derived((list ?? []).filter((x) => !gone.includes(x.id)))
  const inFile = $derived(e.files.some((f) => f.width > 0)), given = $derived(pic ? !pic.use : e.cover === 'chosen' || e.cover === 'online')

  async function look(ev?: SubmitEvent) {
    ev?.preventDefault()
    if (!name.trim()) return
    const mine = ++turn
    busy = 'look'
    error = ''
    list = null
    gone = []
    try { const l = await get<Found[]>(`/covers?album=${encodeURIComponent(name.trim())}&artist=${encodeURIComponent(by.trim())}`); if (mine === turn) list = l } catch (x) { if (mine === turn) error = (x as Error).message } finally { if (mine === turn) busy = '' }
  }
  // svelte-ignore state_referenced_locally
  if (e.covers) look()
  $effect(() => () => { turn++ })
  async function allow() { try { await put('/server', { onlineCovers: true }); allowed(); look() } catch (x) { error = (x as Error).message } }
  async function send(f?: File) {
    if (!f) return
    error = ''
    if (f.size > 20 << 20) { error = 'This picture is too large. The limit is 20 MB.'; return }
    busy = 'send'
    try {
      const r = await fetch('/api/v1/pictures', { method: 'POST', body: f }).catch(() => { throw new Error('Grooly cannot reach the server.') }), v = await r.json().catch(() => null)
      if (!r.ok) throw new Error(v?.error ?? 'Something went wrong.')
      choose({ src: URL.createObjectURL(f), picture: v.id }, 'chosen by you')
    } catch (x) { error = (x as Error).message; busy = '' }
  }
</script>

<dialog use:modal={{ esc: close, first: () => title?.focus({ preventScroll: true }) }} class="ed over" aria-labelledby="pa-h">
  <div class="ed-top"><h2 id="pa-h" tabindex="-1" bind:this={title}>Cover</h2><button type="button" class="i" style="width:48px;height:48px" aria-label="Close" onclick={close}><Icon name="x" /></button></div>
  <div class="ed-body">
    <div class="row" style="gap:10px"><label class="p"><Icon name="image" size={20} />{busy === 'send' ? 'Reading…' : 'Choose a picture'}<input class="hid" type="file" accept="image/jpeg,image/png,image/gif,image/webp" disabled={busy === 'send'} onchange={(ev) => { const el = ev.currentTarget; send(el.files?.[0]); el.value = '' }}></label>
      {#if given}<button type="button" class="p" onclick={() => choose(e.cover === 'chosen' || e.cover === 'online' ? { src: '', use: 'file' } : null, 'from the file')}><Icon name={inFile ? 'file' : 'trash'} size={20} />{inFile ? 'Use the file’s cover' : 'Remove the cover'}</button>{/if}</div>
    {#if e.covers}
      <h3>Or choose one found online</h3>
      <form onsubmit={look}><div class="ed-field"><label><span>Album</span><input bind:value={name} autocomplete="off" maxlength="200"></label></div><div class="ed-field"><label><span>Artist</span><input bind:value={by} autocomplete="off" maxlength="200"></label></div><button class="p" disabled={!name.trim()}>Search</button></form>
      <div class="got" aria-live="polite">
        {#if busy === 'look'}<p class="soft">Looking…</p>
        {:else if error}<p class="err" role="alert">{error}</p>
        {:else if list && left.length}<ul>{#each left as x (x.id)}<li><button type="button" onclick={() => choose({ src: `/api/v1/covers/${x.id}`, from: x.id, album: x.title }, 'chosen by you')}><img src="/api/v1/covers/{x.id}" alt="" onerror={() => (gone = [...gone, x.id])}><b>{x.title}</b><small>{[x.artist, x.year || ''].filter(Boolean).join(', ')}</small></button></li>{/each}</ul>
        {:else if list}<p class="soft">No cover found. Try a shorter name, or leave the artist empty.</p>{/if}
      </div>
      <p class="small soft">Only these two names are sent, to MusicBrainz. The pictures come from the Cover Art Archive.</p>
    {:else}
      {#if error}<p class="err" role="alert">{error}</p>{/if}
      <p class="soft">Finding covers online is off on this server. If you switch it on, Grooly also looks for covers of albums that have none.</p><div><button type="button" class="p" onclick={allow}>Switch it on</button></div>
    {/if}
  </div>
</dialog>

<style>
  h3 { font-size: 17px; line-height: 24px; font-weight: 500 }
  label.p { position: relative; cursor: pointer }
  label.p:focus-within { outline: 2px solid #fff; outline-offset: 3px }
  form { display: grid; grid-template-columns: minmax(0, 1fr) minmax(0, 1fr) auto; gap: 10px; align-items: center }
  .got { min-height: 140px }
  ul { list-style: none; margin: 0; padding: 0; display: grid; grid-template-columns: repeat(auto-fill, minmax(130px, 1fr)); gap: 18px 14px }
  li button { width: 100%; border: 0; background: none; color: #fff; padding: 0; text-align: left; cursor: pointer; font: 400 14px/19px Roboto, system-ui, sans-serif; border-radius: 10px; overflow-wrap: anywhere }
  li button:hover img { opacity: .8 }
  li img { width: 100%; aspect-ratio: 1; object-fit: cover; border-radius: 10px; display: block; margin-bottom: 8px; background: #2c2c2c }
  li b { display: block; font-weight: 500 } li small { color: #c4c4c4; font-size: 13px }
  @media (max-width: 560px) { form { grid-template-columns: 1fr 1fr } form .p { grid-column: 1 / -1 } ul { grid-template-columns: repeat(auto-fill, minmax(100px, 1fr)) } }
</style>
