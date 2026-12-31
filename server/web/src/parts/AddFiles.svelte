<script lang="ts">
  // Music files from the owner's own computer. They also complete requests that wait for them.
  import { get, type Folder } from '../api'
  import { asks, notes } from '../state.svelte'
  import Icon from './Icon.svelte'
  type Added = { name: string; title: string; by: string; error: string }
  let folders = $state.raw<Folder[] | null>(null), error = $state(''), target = $state(''), sending = $state(false), added = $state.raw<Added[]>([]), hot = $state(false)
  get<Folder[]>('/folders').then((l) => (folders = l)).catch((e) => (error = e.message))
  async function files(l?: FileList | null) {
    if (!l?.length || sending) return
    const f = new FormData()
    for (const x of l) f.append('file', x)
    sending = true
    added = []
    try {
      const r = await fetch('/api/v1/add?folder=' + target, { method: 'POST', body: f }), v = await r.json()
      if (!r.ok) throw new Error(v.error)
      added = v
      setTimeout(() => asks.touch(), 1500)
    } catch (e) { notes.say((e as Error).message) } finally { sending = false }
  }
</script>

<section class="sec"><p class="soft">Use music you have the right to use, such as bought songs or your own CDs.</p>
  {#if error}<p class="err" role="alert">{error}</p>{/if}
  {#if folders?.length}<label class="drop" class:hot ondragover={(e) => { e.preventDefault(); hot = true }} ondragleave={() => (hot = false)} ondrop={(e) => { e.preventDefault(); hot = false; files(e.dataTransfer?.files) }}><Icon name="into" size={30} /><span style="flex:1;min-width:220px"><b>{sending ? 'Adding…' : 'Drop music files here, or choose them'}</b><span class="small soft" style="display:block">Grooly names each file, and completes the requests waiting for it. It never replaces a file.</span></span><span class="p" aria-hidden="true">Choose files</span><input class="hid" type="file" multiple accept="audio/*,.flac,.m4a,.opus,.wma" disabled={sending} onchange={(e) => { files(e.currentTarget.files) }}></label>
    {#if folders.length > 1}<label class="row small">Put new music in<select class="in" style="height:44px;width:auto;max-width:100%" bind:value={target}><option value="">The folder for new songs</option>{#each folders as f}<option value={f.id}>{f.path}</option>{/each}</select></label>{/if}
  {:else if folders}<p class="soft">Add a music folder first.</p><div><a class="p" href="/server?tab=Folders"><Icon name="folder" size={22} />Music folders</a></div>{/if}
  {#if added.length}<ul class="list" role="status">{#each added as a}<li class="r"><Icon name={a.error ? 'x' : 'check'} /><span style="min-width:0"><span class="cut" style="display:block;font-weight:500">{a.error ? a.name : a.title}</span><span class="small" class:err={!!a.error} class:soft={!a.error}>{a.error || a.by}</span></span></li>{/each}</ul>{/if}</section>

<style>
  b { font-size: 17px; line-height: 24px; font-weight: 500 }
  .drop { position: relative; display: flex; align-items: center; gap: 18px; flex-wrap: wrap; border-radius: 18px; border: 1px dashed rgba(255,255,255,.42); padding: 22px 24px; cursor: pointer }
  .drop:focus-within { outline: 2px solid #fff; outline-offset: 3px }
  .hot { background: rgba(255,255,255,.1) }
</style>
