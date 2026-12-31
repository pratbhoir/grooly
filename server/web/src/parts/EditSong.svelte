<script lang="ts">
  // Everything about changing one song: typing, finding it online, its cover, and saving, with the file if asked.
  import { get, many, post, type Song } from '../api'
  import { FIELDS, GUESSED, base, changed as differs, inFile, nameOf, movedTo, news, toSend, toWrite, words, type Edit, type FileResult, type Hit, type Pic } from '../editing'
  import { modal } from '../modal'
  import { changed, notes, over, renamed, router, undo } from '../state.svelte'
  import Cover from './Cover.svelte'
  import FindOnline from './FindOnline.svelte'
  import Icon from './Icon.svelte'
  import PickArt from './PickArt.svelte'

  const song = over.edit![0], back = over.back
  let seek = over.seek
  over.back = over.seek = false
  let e = $state.raw<Edit | null>(null), error = $state(''), old = $state(false)
  let now = $state<Record<string, string>>({}), how = $state<Record<string, string>>({}), before: Record<string, string> = {}
  let online = $state.raw(new Set<string>()), all = $state(false), pic = $state.raw<Pic | null>(null), was: Pic | null = null
  let box = $state(false), busy = $state(false), said = $state(''), clash = $state('')
  let sheet = $state<'' | 'find' | 'cover' | 'leave' | 'allow'>('')
  let head = $state<HTMLElement>(), draft = $state<HTMLElement>(), hasCover = $state(true)

  const values = (x: Edit) => Object.fromEntries(FIELDS.map(([k]) => [k, x.fields[k].value]))
  async function load() {
    error = ''
    try {
      const x = await get<Edit>(`/songs/${song.id}/edit`)
      e = x
      now = values(x)
      hasCover = !!x.cover
      if (seek) { seek = false; via = true; sheet = 'find' }
    } catch (x) { error = (x as Error).message }
  }
  load()
  let via = false // looking online was the first thing asked for, so closing it closes this too

  const diff = $derived(e ? differs(e, now) : []), any = $derived(diff.length > 0 || !!pic || all)
  const moved = $derived(!!e && movedTo(e, now))
  const write = $derived(e ? toWrite(e, now, pic, all, moved) : [])
  const good = $derived(e ? e.files.filter((f) => !f.problem) : []), bad = $derived(e ? e.files.filter((f) => f.problem) : [])
  const locked = $derived(!!e && !good.length), barred = $derived(bad.find((f) => f.locked))
  const on = $derived(box && !locked)
  const empty = (k: string) => (k === 'title' || k === 'album') && !(now[k] ?? '').trim()
  const wrong = $derived(empty('title') || empty('album'))
  const can = $derived(!!e && !busy && !wrong && (any || (on && write.length > 0)))
  const large = $derived(write.includes('cover') ? Math.max(0, ...good.map((f) => Math.min(f.width, f.height))) : 0)
  const why = $derived.by(() => {
    if (!e) return ''
    if (locked) return e.files[0]?.problem ? (e.files[0].locked ? 'Grooly may not change the files in this folder.' : e.files[0].problem) : 'The file is not there just now.'
    if (!on) return 'Off: only Grooly shows your changes, and the file stays as it is.'
    if (!write.length) return 'The file has these details already.'
    const where = good.length > 1 ? many(good.length, 'file') + ' of this song' : base(good[0].path)
    return `Writes to ${where}: ${words(write)}.` + (large > 1000 ? ` Its cover of ${large} × ${large} is replaced by one of up to 1000 × 1000.` : '') + (write.some((k) => k === 'cover' || k === 'year') && e.albumSongs > 1 && !moved ? ' The files of the other songs on the album stay as they are.' : '')
      + (bad.length ? ` Not to ${bad.length === 1 ? base(bad[0].path) : many(bad.length, 'other file')}: ${bad[0].problem}` : '')
  })
  function notesOf(k: string): string[] {
    const f = e!.fields[k], v = (now[k] ?? '').trim(), file = inFile(e!, k), web = online.has(k)
    if (empty(k)) return ['This can’t be empty']
    const t: string[] = []
    if (k === 'album' && v !== f.value) t.push(`Only this song moves to “${v}”. To rename the whole album, edit it on its own page.`)
    if (k === 'year' && v !== f.value && e!.albumSongs > 1 && !moved) t.push(`For all ${e!.albumSongs} songs of the album`)
    if (k === 'year' && v === f.value && moved) return ['The other album keeps its own year. Type one to change it']
    if (v === f.value && GUESSED.includes(f.from) && v) t.push(f.from === 'name' ? 'From the file or folder name' : 'A guess, not in the file')
    else if (v !== file && (file || !web)) t.push('In the file: ' + (file || 'empty'))
    if (!t.length && !web && k === 'artist') t.push('Separate several artists with a semicolon')
    return t
  }
  const returns = (k: string) => { const f = e!.fields[k]; return f.base !== (now[k] ?? '').trim() && f.base !== '' && (f.from === 'you' || f.from === 'online' || diff.includes(k)) && !(all && f.plain === (now[k] ?? '').trim()) }
  const ownAll = $derived(!!e && !all && FIELDS.some(([k]) => (now[k] ?? '').trim() !== e!.fields[k].plain && !GUESSED.includes(e!.fields[k].from)))

  function typed(k: string, el: HTMLInputElement) {
    if (k === 'year' || k === 'no' || k === 'disc') el.value = el.value.replace(/\D/g, '').slice(0, k === 'year' ? 4 : 3)
    now[k] = el.value
    how[k] = 'you typed this'
    if (online.has(k)) online = new Set([...online].filter((x) => x !== k))
    said = ''
  }
  function filed(k: string, el: HTMLElement) {
    now[k] = e!.fields[k].base
    how[k] = 'from the file'
    online = new Set([...online].filter((x) => x !== k));
    el.closest('.ed-field')?.querySelector('input')?.focus({ preventScroll: true })
  }
  function allFile() {
    for (const [k] of FIELDS) { if (now[k] !== e!.fields[k].plain) how[k] = 'from the file'; now[k] = e!.fields[k].plain }
    online = new Set()
    all = true
    said = 'The form shows the file’s details. Not saved yet.'
    head?.focus({ preventScroll: true })
  }
  // What the form had before anything online: each new choice starts from there.
  const bare = () => Object.fromEntries(FIELDS.map(([k]) => [k, online.has(k) ? before[k] : now[k] ?? '']))
  const bareArt = () => (online.has('cover') ? was : pic)
  function unfind() {
    now = bare()
    pic = bareArt()
    online = new Set()
    said = 'Online details taken out'
    head?.focus({ preventScroll: true })
  }
  function take(hit: Hit, ticks: Set<string>) {
    const start = bare(), art = bareArt()
    before = start
    was = art
    now = { ...start }
    pic = art
    for (const k of ticks) {
      if (k === 'cover') { pic = { src: `/api/v1/covers/${hit.group}`, from: hit.group, album: hit.to.album }; delete how.cover } else { now[k] = hit.to[k]; delete how[k] }
    }
    online = new Set(ticks)
    said = `${many(ticks.size, 'detail')} filled in. Not saved yet.`
    via = false
    sheet = ''
    setTimeout(() => { draft?.scrollIntoView({ block: 'nearest' }); draft?.focus({ preventScroll: true }) })
  }
  function art(p: Pic | null, from: string) {
    pic = p
    if (p) how.cover = from; else delete how.cover
    online = new Set([...online].filter((x) => x !== 'cover'))
    sheet = ''
  }
  function shut() {
    const all = via && !any
    via = false
    sheet = ''
    if (all) leave()
  }
  function leave() { over.edit = null; if (back) over.details = song }
  const close = () => { if (busy) return; if (any) sheet = 'leave'; else leave() }

  async function save(ev?: SubmitEvent) {
    ev?.preventDefault()
    if (!can || !e) return
    busy = true
    error = clash = ''
    said = on ? 'Saving, also in the file' : 'Saving'
    const mine = e
    try {
      const r = await post<{ change: { id: string }; files: FileResult[]; song: Song }>(`/songs/${song.id}/edit`, { version: mine.version, ...toSend(mine, now, online, all), cover: pic ? { from: pic.from, picture: pic.picture, use: pic.use } : {}, file: on && write.length > 0 })
      if (pic || r.song.albumId !== mine.albumId) { changed(mine.albumId); changed(r.song.albumId) }
      const failed = r.files.filter((f) => !f.saved), text = !r.files.length ? 'Saved in Grooly' : failed.length ? (failed.length < r.files.length ? `Saved in Grooly and in ${r.files.length - failed.length} of ${r.files.length} files` : 'Saved in Grooly, but not in the file') : `Saved in Grooly and in ${r.files.length > 1 ? many(r.files.length, 'file') : 'the file'}`
      over.told = { song: song.id, text, change: r.change.id, files: failed }
      over.edit = null
      if (back || failed.length) over.details = r.song
      else notes.say(text, { label: 'Undo', run: () => undo(r.change.id) })
      await renamed()
      if (router.parts[0] === 'album' && router.parts[1] === mine.albumId && r.song.albumId !== mine.albumId && mine.albumSongs === 1) router.go('/album/' + r.song.albumId, true)
    } catch (x) {
      error = (x as Error).message
      // Somebody else may have changed the song: show it, and keep what was typed here.
      const next = await get<Edit>(`/songs/${song.id}/edit`).catch(() => null)
      if (next && next.version !== mine.version) {
        const l = news(mine, next), kept = differs(mine, now)
        for (const k of l) if (!kept.includes(k)) now[k] = next.fields[k].value
        e = next
        clash = l.length ? `The ${words(l)} of this song ${l.length > 1 ? 'were' : 'was'} changed in the meantime.` : 'This song was changed in the meantime.'
        error = ''
      }
    } finally { busy = false }
  }
  async function check() {
    const x = await get<Edit>(`/songs/${song.id}/edit`).catch(() => null)
    if (!x) return
    e = { ...e!, files: x.files }
    old = x.files.every((f) => f.problem)
    if (!old) { sheet = ''; said = 'Grooly can change this folder now' }
  }
  const art_ = $derived(pic && !pic.use ? pic.src : '')
</script>

<dialog use:modal={{ esc: close, first: () => head?.focus({ preventScroll: true }) }} class="ed" aria-labelledby="ed-h">
  <form onsubmit={save} novalidate>
    <div class="ed-top"><h2 id="ed-h" tabindex="-1" bind:this={head}>Edit song</h2><button type="button" class="i" style="width:48px;height:48px" aria-label="Close" disabled={busy} onclick={close}><Icon name="x" /></button></div>
    {#if !e}
      <div class="ed-body">{#if error}<p class="err" role="alert">{error}</p><div><button type="button" class="p" onclick={load}>Try again</button></div>{:else}<p class="soft" role="status">Reading…</p>{/if}</div>
    {:else}
      <div class="ed-body" inert={busy}>
        {#if clash}<div class="ed-state warn" role="alert"><Icon name="alert" /><div><b>{clash}</b>What you changed here is still in the form. Save again if yours is right.</div></div>{/if}
        {#if online.size}<div class="draft ed-draft" tabindex="-1" bind:this={draft}><span>{many(online.size, 'detail')} found online, not saved yet</span><button type="button" class="ed-link" onclick={unfind}>Undo online details</button></div>{/if}
        <div class="cols">
          <div class="pic">
            <div class="art">{#if art_}<img src={art_} alt="New cover">{:else}<Cover id={pic?.use && !e.files.some((f) => f.width) ? '0' : e.albumId} size="100%" r={12} lazy={false} />{/if}</div>
            <div class="do">
              <button type="button" class="p" class:solid={!any} onclick={() => (sheet = 'find')}><Icon name="search" size={20} />Find online</button>
              <button type="button" class="p" onclick={() => (sheet = 'cover')}><Icon name="image" size={20} />{hasCover || pic ? 'Change cover' : 'Add a cover'}</button>
              {#if pic}<button type="button" class="ed-link" onclick={() => art(null, '')}>Undo cover change</button>{/if}
            </div>
            {#if pic}<p class="small soft wide">{moved ? 'For the album this song moves to' : e.albumSongs > 1 ? `Shown on all ${e.albumSongs} songs of “${e.fields.album.value}”` : 'Shown for the whole album'}</p>{/if}
          </div>
          <div class="fields">
            {#each FIELDS as [k, label, w] (k)}
              {@const t = notesOf(k)}{@const web = online.has(k)}
              <div class="ed-field {w}" class:web class:bad={empty(k)}>
                <label><span>{label}</span><input value={now[k]} oninput={(ev) => typed(k, ev.currentTarget)} inputmode={w === 'w2' ? 'numeric' : 'text'} autocomplete="off" maxlength="300" aria-invalid={empty(k)} aria-describedby="ed-{k}"></label>
                <p id="ed-{k}" hidden={!web && !t.length && !returns(k)}><span>{#if web}<b>Found online</b>{/if}{#each t as x}<i>{x}</i>{/each}</span>{#if returns(k)}<button type="button" class="ed-link" aria-label="Put back the file’s {nameOf(k)}" onclick={(ev) => filed(k, ev.currentTarget)}>{e.fields[k].base === e.fields[k].file ? 'Put back the file’s' : 'Put back'}</button>{/if}</p>
              </div>
            {/each}
            {#if ownAll}<button type="button" class="ed-link w6" onclick={allFile}>Put back all of the file’s details</button>{/if}
          </div>
        </div>
      </div>
      <div class="foot">
        {#if error}<p class="err" role="alert">{error}</p>{/if}
        <div class="tick" inert={busy}>
          <label class:off={locked}><input type="checkbox" class="ed-tick" checked={on} disabled={locked} aria-describedby="ed-why" onchange={(ev) => (box = ev.currentTarget.checked)}><b>Also save in the music file</b></label>
          <p id="ed-why" class="small soft">{why}</p>
          {#if barred}<button type="button" class="ed-link" onclick={() => { old = false; sheet = 'allow' }}>How to allow it</button>{/if}
        </div>
        <button class="p solid save" disabled={!can}>{busy ? 'Saving…' : on && write.length ? `Save to ${many(good.length, 'file')}` : 'Save'}</button>
      </div>
    {/if}
  </form>
  <p class="hid" role="status">{said}</p>

  {#if e && sheet === 'find'}<FindOnline {e} before={bare()} {how} covered={bareArt() ? !bareArt()!.use : hasCover} artSrc={bareArt()?.src ?? ''} close={shut} {take} allowed={() => (e = { ...e!, online: true })} />{/if}
  {#if e && sheet === 'cover'}<PickArt {e} album={now.album} artist={now.albumArtist || now.artist} {pic} close={() => (sheet = '')} choose={art} allowed={() => (e = { ...e!, covers: true })} />{/if}
  {#if sheet === 'leave'}
    <dialog use:modal={{ esc: () => (sheet = '') }} class="ed over ask" aria-label="Discard your changes?">
      <div class="ed-top"><h2>Discard your changes?</h2></div><div class="ed-body"><p class="soft">They are not saved yet.</p></div>
      <div class="ed-end"><button type="button" class="p" onclick={() => (sheet = '')}>Keep editing</button><button type="button" class="p solid" onclick={leave}>Discard</button></div>
    </dialog>
  {/if}
  {#if sheet === 'allow'}
    <dialog use:modal={{ esc: () => (sheet = '') }} class="ed over ask" aria-label="Let Grooly change your music files">
      <div class="ed-top"><h2>Let Grooly change your music files</h2></div>
      <div class="ed-body">
        <p class="soft" style="overflow-wrap:anywhere">{barred?.problem}</p>
        <p class="soft">In CasaOS, open the app’s settings and set the music folder like this:</p><pre>- read_only: false
  target: /music</pre>
        <p class="soft">With Grooly’s own compose.yaml, write this in <b>.env</b> instead:</p><pre>MUSIC_READ_ONLY=false</pre>
        <p class="soft">Then save, so that the app starts again. Grooly can then change every file in this folder.</p>
        {#if old}<p class="err" role="alert">Grooly still may not write there.</p>{/if}
      </div>
      <div class="ed-end"><button type="button" class="p" onclick={() => (sheet = '')}>Close</button><button type="button" class="p solid" onclick={check}>Check again</button></div>
    </dialog>
  {/if}
</dialog>

<style>
  form { display: flex; flex-direction: column; min-height: 0; flex: 1 }
  .cols { display: grid; grid-template-columns: 200px minmax(0, 1fr); gap: 28px }
  .pic { display: grid; gap: 14px; align-content: start }
  .art { border-radius: 12px; overflow: hidden }
  .art img { display: block; width: 100%; aspect-ratio: 1; object-fit: cover; background: #2c2c2c }
  .do { display: grid; gap: 10px }
  .fields { display: grid; grid-template-columns: repeat(6, minmax(0, 1fr)); gap: 12px; align-items: start }
  .fields > * { min-width: 0 }
  .w2 { grid-column: span 2 } .w3 { grid-column: span 3 } .w6 { grid-column: span 6 }
  .ed-field p { display: flex; flex-wrap: wrap; gap: 0 12px; align-items: center; justify-content: space-between; padding: 5px 16px 0; font-size: 13px; line-height: 18px; color: #c4c4c4; overflow-wrap: anywhere }
  .ed-field p[hidden] { display: none }
  .ed-field p span { flex: 1 1 120px }
  .ed-field i { font-style: normal; display: block }
  .ed-field b { color: #8fe3a5; font-weight: 500; display: block }
  .ed-field .ed-link { font-size: 14px; margin: -8px 0 }
  .web label { box-shadow: inset 0 0 0 1px #8fe3a5 }
  .bad p { color: #ffb4a8 }
  .bad label { box-shadow: inset 0 0 0 2px #ffb4a8 }
  .draft { display: flex; flex-wrap: wrap; gap: 4px 14px; align-items: center; justify-content: space-between; background: #17301f; border-radius: 14px; padding: 6px 16px; font-size: 15px }
  .draft span { flex: 1 1 170px }
  .foot { flex: none; display: grid; grid-template-columns: minmax(0, 1fr) auto; gap: 6px 20px; align-items: center; padding: 14px 24px 18px; border-top: 1px solid rgba(255,255,255,.12) }
  .foot .err { grid-column: 1 / -1 }
  .tick label { display: flex; gap: 14px; align-items: center; min-height: 44px; cursor: pointer; width: fit-content }
  .tick label.off { cursor: default; color: #a8a8a8 }
  .tick b { font-weight: 500 }
  .tick p { margin-left: 38px; overflow-wrap: anywhere }
  .tick .ed-link { margin-left: 38px }
  .save { min-width: 150px }
  pre { margin: 0; background: #0c0c0c; border-radius: 10px; padding: 12px 14px; font: 14px/1.6 ui-monospace, Consolas, monospace; overflow-x: auto }
  @media (max-width: 760px) {
    .cols { grid-template-columns: minmax(0, 1fr); gap: 18px }
    .pic { grid-template-columns: 112px minmax(0, 1fr); align-items: center }
    .wide { grid-column: 1 / -1 }
    .foot { grid-template-columns: minmax(0, 1fr); padding: 6px 16px 14px }
    .save { width: 100% }
  }
  @media (max-height: 560px) { .tick p { display: none } }
</style>
