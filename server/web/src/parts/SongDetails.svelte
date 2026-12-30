<script lang="ts">
  // Everything Grooly knows about one song, and where each detail came from.
  import { clock, get, post, type Details, type Field } from '../api'
  import { me, notes, over, renamed, trying, undo } from '../state.svelte'
  import Cover from './Cover.svelte'
  import Icon from './Icon.svelte'

  const song = over.details!
  let d = $state.raw<Details | null>(null), error = $state(''), busy = $state(false)
  const load = () => get<Details>(`/songs/${song.id}/details`).then((x) => { d = x; error = '' }).catch((e) => (error = e.message))
  $effect(() => { over.edited; load() })

  const rows = [['title', 'Title'], ['artist', 'Artists'], ['album', 'Album'], ['albumArtist', 'Album artist'], ['year', 'Year'], ['no', 'Track'], ['disc', 'Disc'], ['genre', 'Genre'], ['lang', 'Language']] as const
  const from = { you: 'You', online: 'Online', tidied: 'Tidied', file: 'File', name: 'File name', artist: 'Artist’s genre', folder: 'Folder', script: 'Letters', '': '' }
  const was = (f: Field) => (f.from === 'you' || f.from === 'online' || f.from === 'tidied') && f.file !== f.value ? f.file : ''
  const size = (n: number) => (n / 1048576).toFixed(1) + ' MB'
  const shown = (el: HTMLDialogElement) => { el.showModal() }

  async function useFile() {
    busy = true
    const c = await trying(() => post<{ id: string }>('/details/reset', { ids: [song.id] }))
    if (c) {
      await renamed()
      if (c.id !== '0') notes.say('Showing the file’s own details', { label: 'Undo', run: () => undo(c.id) })
    }
    busy = false
  }
  const tidied = $derived(!!d && Object.values(d.fields).some((f) => f.from === 'tidied'))
</script>

<dialog use:shown onclose={() => (over.details = null)} aria-label="Song details">
  <div class="head"><h2>Song details</h2><button type="button" class="i" style="width:44px;height:44px" aria-label="Close" onclick={() => (over.details = null)}><Icon name="x" /></button></div>
  <div class="who"><div class="pic"><Cover id={song.albumId} size={64} /></div><div style="min-width:0"><b>{d?.fields.title.value ?? song.title}</b><span class="soft small">{d?.fields.artist.value.replaceAll(';', ',') ?? song.artist}</span></div></div>
  {#if error}<p class="err" role="alert">{error}</p><div><button type="button" class="f" onclick={load}>Try again</button></div>
  {:else if !d}<p class="soft" role="status">Reading…</p>
  {:else}
    <dl>
      {#each rows as [k, label]}
        {@const f = d.fields[k]}
        <div><dt>{label}</dt><dd class:soft={!f.value}>{f.value || 'Not set'}{#if was(f)}<span class="small soft">In the file: {was(f)}</span>{/if}</dd><dd class="tag">{#if f.from}<span class:mine={f.from === 'you'}>{from[f.from]}</span>{/if}</dd></div>
      {/each}
      <div><dt>Cover</dt><dd class:soft={!d.cover}>{d.cover === 'file' ? 'From the file or its folder' : d.cover === 'online' ? 'Found online' : d.cover === 'chosen' ? 'Chosen by you' : 'No cover'}</dd><dd class="tag"></dd></div>
      <div><dt>Lyrics</dt><dd class:soft={!d.lines}>{d.words === 'music' ? 'This song has no words' : d.words === 'unasked' ? 'Not looked up yet. Open the lyrics to look.' : !d.words ? 'None found' : `${d.words.startsWith('timed') ? 'Follow the song' : 'Without times'}, ${d.lines} ${d.lines === 1 ? 'line' : 'lines'}`}</dd><dd class="tag">{#if d.lines}<span>{d.words?.endsWith('file') ? 'File' : 'LRCLIB'}</span>{/if}</dd></div>
      <div><dt>Length</dt><dd>{clock(d.ms)}</dd><dd class="tag"></dd></div>
      <div><dt>File</dt><dd>{d.format.toUpperCase()} · {d.kbps} kbps · {size(d.size)}{#if d.path}<span class="small soft path">{d.path}</span>{/if}</dd><dd class="tag"></dd></div>
    </dl>
    <p class="small soft">You: typed by you. Online: found online. Tidied: junk taken out. File: as the file says.</p>
    {#if me.owner}
      <div class="row" style="gap:10px;justify-content:flex-end">
        {#if d.edited || tidied}<button type="button" class="p" disabled={busy} onclick={useFile}>Use the file’s details</button>{/if}
        <button type="button" class="p" onclick={() => { over.update = { songs: [song], name: song.title }; over.details = null }}><Icon name="search" size={20} />Find details</button>
        <button type="button" class="p solid" onclick={() => { over.edit = [song]; over.details = null }}><Icon name="edit" size={20} />Edit</button>
      </div>
      <p class="small soft">Your music files are not changed.</p>
    {/if}
  {/if}
</dialog>

<style>
  dialog { border: 1px solid rgba(255,255,255,.12); background: #1d1d1d; color: #fff; font-family: Roboto, system-ui, sans-serif; padding: 24px; margin: 0 0 0 auto; height: 100dvh; max-height: 100dvh; width: min(460px, 100vw); border-radius: 22px 0 0 22px; border-width: 0 0 0 1px; box-sizing: border-box; overflow: auto }
  dialog[open] { display: flex; flex-direction: column; gap: 16px }
  .who { display: flex; align-items: center; gap: 14px }
  .pic { width: 64px; flex: none }
  .who b, .who span { display: block; overflow-wrap: anywhere }
  .who b { font-size: 18px; line-height: 24px }
  dialog::backdrop { background: rgba(0,0,0,.65) }
  dl { margin: 0 }
  dl > div { display: grid; grid-template-columns: 104px minmax(0, 1fr) auto; gap: 12px; align-items: baseline; padding: 10px 0; border-top: 1px solid rgba(255,255,255,.12) }
  dt { color: #b3b3b3; font-size: 14px }
  dd { margin: 0; font-size: 15px; line-height: 21px; overflow-wrap: anywhere }
  dd > span { display: block }
  .path { word-break: break-all }
  .tag span { font-size: 12px; font-weight: 500; line-height: 16px; padding: 2px 8px; border-radius: 9px; background: rgba(255,255,255,.1); color: #c4c4c4; white-space: nowrap }
  .tag .mine { background: #fff; color: #0f0f0f }
  @media (max-width: 760px) { dialog { width: 100vw; max-width: 100vw; border-radius: 0 } }
</style>
