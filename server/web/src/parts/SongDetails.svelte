<script lang="ts">
  // Everything Grooly knows about one song, and where each detail came from.
  import { clock, get, post, type Details, type Field } from '../api'
  import { base, words, type Edit, type FileResult } from '../editing'
  import { me, over, renamed, undo } from '../state.svelte'
  import Cover from './Cover.svelte'
  import Icon from './Icon.svelte'

  const song = over.details!
  let d = $state.raw<Details | null>(null), error = $state(''), busy = $state(false)
  const load = () => get<Details>(`/songs/${song.id}/details`).then((x) => { d = x; error = '' }).catch((e) => (error = e.message))
  let e = $state.raw<Edit | null>(null) // only the owner may see and change what is behind it
  const more = () => { if (me.owner) get<Edit>(`/songs/${song.id}/edit`).then((x) => (e = x)).catch(() => {}) }
  $effect(() => { over.edited; load(); more() })
  const told = $derived(over.told?.song === song.id ? over.told : null)
  // What Grooly shows and the file does not say yet.
  const waiting = $derived(e ? [...Object.keys(e.fields).filter((k) => (e!.fields[k].from === 'you' || e!.fields[k].from === 'online') && e!.fields[k].value !== e!.fields[k].file), ...(e.lacks ? ['cover'] : [])] : [])
  const good = $derived(e ? e.files.filter((f) => !f.problem) : [])

  const rows = [['title', 'Title'], ['artist', 'Artists'], ['album', 'Album'], ['albumArtist', 'Album artist'], ['year', 'Year'], ['no', 'Track'], ['disc', 'Disc'], ['genre', 'Genre'], ['lang', 'Language']] as const
  const from = { you: 'You', online: 'Online', tidied: 'Tidied', file: 'File', name: 'File name', artist: 'Artist’s genre', folder: 'Folder', script: 'Letters', '': '' }
  const was = (f: Field) => (f.from === 'you' || f.from === 'online' || f.from === 'tidied') && f.file !== f.value ? f.file : ''
  const size = (n: number) => (n / 1048576).toFixed(1) + ' MB'
  const shown = (el: HTMLDialogElement) => { el.showModal() }

  // Writes to the file what only Grooly shows, or goes on with files that could not be written.
  async function write() {
    busy = true
    error = ''
    try {
      const files = told?.files.length ? (await post<{ files: FileResult[] }>(`/songs/${song.id}/files`, { change: told.change, paths: told.files.map((f) => f.path) })).files : null
      if (files) over.told = { ...told!, files: files.filter((f) => !f.saved), text: files.every((f) => f.saved) ? 'Saved in the file too' : told!.text }
      else {
        const r = await post<{ change: { id: string }; files: FileResult[] }>(`/songs/${song.id}/edit`, { version: e!.version, file: true }), bad = r.files.filter((f) => !f.saved)
        over.told = { song: song.id, text: bad.length ? 'It could not be saved in the file' : 'Saved in the file', change: r.change.id, files: bad }
      }
      await renamed()
    } catch (x) { problem = (x as Error).message }
    busy = false
  }
  let problem = $state('')
  async function takeBack() { busy = true; await undo(e!.last!.id); busy = false }
  const open = (seek: boolean) => { over.back = true; over.seek = seek; over.told = null; over.edit = [song]; over.details = null }
</script>

<dialog use:shown onclose={() => { over.details = null; if (!over.edit) over.told = null }} aria-label="Song details">
  <div class="head"><h2>Song details</h2><button type="button" class="i" style="width:44px;height:44px" aria-label="Close" onclick={() => (over.details = null)}><Icon name="x" /></button></div>
  <div class="who"><div class="pic"><Cover id={song.albumId} size={64} /></div><div style="min-width:0"><b>{d?.fields.title.value ?? song.title}</b><span class="soft small">{d?.fields.artist.value.replaceAll(';', ',') ?? song.artist}</span></div></div>
  {#if error}<p class="err" role="alert">{error}</p><div><button type="button" class="f" onclick={load}>Try again</button></div>
  {:else if !d}<p class="soft" role="status">Reading…</p>
  {:else}
    {#if me.owner}
      <div class="row" style="gap:10px"><button type="button" class="p" onclick={() => open(false)}><Icon name="edit" size={20} />Edit details</button><button type="button" class="p" onclick={() => open(true)}><Icon name="search" size={20} />Find online</button></div>
      {#if e?.last}<button type="button" class="ed-link" style="margin:-8px 0" disabled={busy} onclick={takeBack}>Undo the last change</button>{/if}
      {#if problem}<p class="err" role="alert">{problem}</p>{/if}
      {#if told?.files.length}<div class="ed-state warn" role="alert"><Icon name="alert" /><div><b>{told.text}</b>{#each told.files as f}<span class="file">{told.files.length > 1 ? base(f.path) + ': ' : ''}{f.problem}</span>{/each}<button type="button" class="p solid" disabled={busy} onclick={write}>{busy ? 'Saving…' : told.files.length > 1 ? 'Try these files again' : 'Try the file again'}</button></div></div>
      {:else if e && waiting.length}<div class="ed-state" role="status"><Icon name="file" /><div><b>{told?.text ?? 'Only Grooly shows your changes'}</b>Other apps still read the old {words(waiting)}.{#if good.length}<br><button type="button" class="p" disabled={busy} onclick={write}>{busy ? 'Saving…' : good.length > 1 ? `Save in ${good.length} files` : 'Save in the file'}</button>{:else if e.files[0]}<span class="file">{e.files[0].locked ? 'Grooly may not change the files in this folder.' : e.files[0].problem}</span>{/if}</div></div>
      {:else if told}<div class="ed-state" role="status"><Icon name="check" /><div><b>{told.text}</b>{#if told.text.includes('file')}Most other apps show it too. Some need to scan your music again.{/if}</div></div>{/if}
    {/if}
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
  .file { display: block; overflow-wrap: anywhere }
  .tag span { font-size: 12px; font-weight: 500; line-height: 16px; padding: 2px 8px; border-radius: 9px; background: rgba(255,255,255,.1); color: #c4c4c4; white-space: nowrap }
  .tag .mine { background: #fff; color: #0f0f0f }
  @media (max-width: 760px) { dialog { width: 100vw; max-width: 100vw; border-radius: 0 } }
</style>
