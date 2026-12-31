<script lang="ts">
  // The owner chooses which recording a song should be, or gives a file of their own.
  import { clock, get, post, type Piece } from '../api'
  import { notes, trying } from '../state.svelte'
  import Icon from './Icon.svelte'
  type Offer = { title: string; artist: string; album: string; ms: number; video: string; sure: boolean }
  let { p, online, close, done }: { p: Piece; online: boolean; close: () => void; done: () => void } = $props() // online: downloads are switched on
  let q = $state(''), offers = $state.raw<Offer[] | null>(null), error = $state(''), sending = $state(false), last = 0
  async function search(words = '') {
    const n = ++last
    offers = null
    error = ''
    try {
      const r = await get<{ q: string; offers: Offer[] }>(`/downloads/${p.id}/offers?q=${encodeURIComponent(words)}`)
      if (n !== last) return
      offers = r.offers
      q = r.q
    } catch (e) { if (n === last) error = (e as Error).message }
  }
  // svelte-ignore state_referenced_locally
  if (online) search()
  async function use(video: string) { if (await trying(() => post('/downloads/' + p.id, { video }), p.song ? 'Chosen. It takes the place of the other one when it is here.' : 'Chosen. It downloads soon.')) { close(); done() } }
  async function own(f?: File | null) {
    if (!f || sending) return
    const b = new FormData()
    b.append('file', f)
    sending = true
    try {
      const r = await fetch('/api/v1/add?song=' + p.id, { method: 'POST', body: b }), v = await r.json()
      if (!r.ok || v[0]?.error) throw new Error(v.error ?? v[0].error)
      notes.say('Your file was added')
      close()
      done()
    } catch (e) { error = (e as Error).message } finally { sending = false }
  }
</script>

<div class="panel pick" role="group" aria-label="Choose a recording of {p.title}">
  <b>{online ? `Which recording is “${p.title}”?` : `Add a file for “${p.title}”`}{p.ms ? ` · ${clock(p.ms)}` : ''}</b>
  {#if online}
    <form class="row" style="flex-wrap:nowrap;gap:10px" onsubmit={(e) => { e.preventDefault(); search(q) }}><label class="hid" for="rq">Search on YouTube Music</label><input id="rq" class="in" placeholder="Artist and title" autocomplete="off" maxlength="200" bind:value={q}><button class="f">Search</button></form>
    {#if !offers && !error}<p class="soft" role="status">Searching…</p>{:else if offers && !offers.length}<p class="soft">Nothing found. Try other words.</p>
    {:else if offers}<ul class="list">{#each offers as o (o.video)}<li class="r"><a class="i" style="width:44px;height:44px" href="https://music.youtube.com/watch?v={o.video}" target="_blank" rel="noreferrer" aria-label="Listen to {o.title} by {o.artist} on YouTube Music" title="Listen on YouTube Music"><Icon name="play" /></a><span class="words"><span class="cut t">{o.title}</span><span class="small soft cut">{[o.artist, o.album, o.ms ? clock(o.ms) : ''].filter(Boolean).join(' · ')}</span>{#if o.sure}<span class="small fits">Name and length fit</span>{/if}</span><button type="button" class="f" aria-label="Use {o.title} by {o.artist}" onclick={() => use(o.video)}>Use this</button></li>{/each}</ul>{/if}
  {/if}
  {#if error}<p class="err" role="alert">{error}</p>{/if}
  <div class="row" style="gap:10px"><label class="f own"><Icon name="file" size={20} />{sending ? 'Adding…' : 'Add my own file'}<input class="hid" type="file" accept="audio/*,.flac,.m4a,.opus,.wma" disabled={sending} onchange={(e) => own(e.currentTarget.files?.[0])}></label><button type="button" class="f" onclick={close}>Close</button></div>
</div>

<style>
  .pick { display: flex; flex-direction: column; gap: 12px; margin: 4px 10px 14px }
  b { font-weight: 500 }
  .words { flex: 1; min-width: 0; display: flex; flex-direction: column }
  .t { display: block; font-size: 15px; line-height: 21px; font-weight: 500 }
  .fits { color: #a9c7f3 }
  .own { position: relative; display: inline-flex; align-items: center; gap: 8px }
  .own:focus-within { outline: 2px solid #fff; outline-offset: 3px }
</style>
