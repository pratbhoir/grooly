<script lang="ts">
  import { day, del, get, long, many, post, put, type Folder, type Request, type User } from '../api'
  import { me, notes, over, router, trying } from '../state.svelte'
  import Downloads from '../parts/Downloads.svelte'
  import Icon from '../parts/Icon.svelte'
  import Mosaic from '../parts/Mosaic.svelte'
  import Switch from '../parts/Switch.svelte'
  import Tabs from '../parts/Tabs.svelte'
  import Reading from '../parts/Reading.svelte'
  import Tidy, { type Look } from '../parts/Tidy.svelte'
  type Scan = { running: boolean; folder: string; done: number; all: number; at: number; new: number; changed: number; missing: number; problems: string[] | null }
  type S = { version: string; totals: { songs: number; albums: number; artists: number; ms: number; bytes: number; missing: number }; scan: Scan; autoApprove: boolean; onlineLyrics: boolean; onlineCovers: boolean; covers: Look; onlineFaces: boolean; faces: Look; volume: Volume; copies: Copies; speakersAway: boolean; googleKey: boolean; linkSongs: boolean; onlineDetails: boolean; tidy: string }
  type Volume = { ready: boolean; on: boolean; running: boolean; paused: boolean; waiting: boolean; done: number; all: number; problem: string }
  type Copies = { ready: boolean; offer: boolean; highest: Quality; most: number; limit: number; used: number; count: number; making: number }
  type Quality = 'original' | 'high' | 'normal' | 'saving'
  const quality = { original: 'Original', high: 'High', normal: 'Normal', saving: 'Saving' }
  const gb = (n: number) => (n < 1e8 ? `${Math.round(n / 1048576)} MB` : `${(n / 1073741824).toFixed(1)} GB`)
  const copies = (o: Partial<{ offer: boolean; highest: Quality; most: number; limit: number }>) => act(() => put('/server', { copies: o }))
  const empty = (c: Copies) => (over.ask = { title: 'Empty the kept copies?', text: `This frees ${gb(c.used)}. Your music files stay. Grooly makes a copy again when someone asks for it.`, button: 'Empty', run: async () => { await del('/copies'); load() } })
  type T = 'People' | 'Requests' | 'Folders' | 'Tidy' | 'Server'
  const asked = $derived(new URLSearchParams(router.path.split('?')[1] ?? '').get('tab') as T | null)
  const tab = $derived<T>(asked ?? 'People')
  let s = $state.raw<S | null>(null), users = $state.raw<User[]>([]), folders = $state.raw<Folder[]>([]), requests = $state.raw<Request[]>([]), error = $state('')
  async function load() {
    try { [s, users, folders, requests] = await Promise.all([get<S>('/server'), get<User[]>('/users'), get<Folder[]>('/folders'), get<Request[]>('/requests')]); error = '' } catch (e) { error = (e as Error).message }
  }
  if (me.owner) load()
  $effect(() => { if (!me.owner) return; const t = setInterval(load, s?.scan.running || s?.covers.running || s?.faces.running ? 1500 : s?.volume.running ? 4000 : 15000); return () => clearInterval(t) })
  const act = async (f: () => Promise<unknown>, done?: string) => { await trying(f, done); await load() }
  const roles = [['owner', 'Owner'], ['member', 'Member'], ['child', 'Child'], ['guest', 'Guest']] as const
  const about = { owner: 'Runs the server', member: 'Own playlists, history and requests', child: 'Like a member; requests always wait for you', guest: 'Can only listen' }
  const languages = ['', 'English', 'Hindi', 'Punjabi', 'Marathi', 'Tamil', 'Telugu', 'Bengali', 'Gujarati', 'Kannada', 'Malayalam', 'Urdu', 'Haryanvi', 'Bhojpuri', 'Spanish', 'French', 'German', 'Italian', 'Portuguese', 'Russian', 'Japanese', 'Korean', 'Chinese', 'Arabic', 'Turkish', 'Persian']
  const tint = (n: string) => `hsl(${[...n].reduce((h, c) => (h * 31 + c.charCodeAt(0)) % 360, 9)} 38% 30%)`

  let nu = $state({ name: '', password: '', role: 'member' }), adding = $state(false), uerr = $state('')
  async function addUser(e: SubmitEvent) {
    e.preventDefault()
    uerr = ''
    try { await post('/users', nu); notes.say(`${nu.name} can sign in now`); nu = { name: '', password: '', role: 'member' }; adding = false; load() } catch (x) { uerr = (x as Error).message }
  }
  const closed = (u: User) => u.closed ?? []
  const edit = (u: User, o: Partial<User>) => act(() => put('/users/' + u.id, { role: u.role, closed: closed(u), ...o }))

  type Disk = { path: string; up: string; folders: { name: string; path: string }[] }
  let disk = $state.raw<Disk | null>(null), path = $state(''), lang = $state(''), ferr = $state('')
  const open = (p: string) => get<Disk>('/disk?path=' + encodeURIComponent(p)).then((d) => { disk = d; path = d.path; ferr = '' }).catch((e) => (ferr = e.message))
  async function addFolder(e: SubmitEvent) {
    e.preventDefault()
    ferr = ''
    try { await post('/folders', { path, lang }); disk = null; path = lang = ''; notes.say('Folder added. Grooly is reading it.'); load() } catch (x) { ferr = (x as Error).message }
  }

  const waiting = $derived(requests.filter((r) => r.state === 'asked')), needs = $derived(requests.filter((r) => r.state === 'approved')), lately = $derived(requests.filter((r) => r.state === 'ready' || r.state === 'declined').slice(0, 20))
  const missing = $derived(needs.reduce((n, r) => n + r.missing.length, 0)), coming = $derived(needs.reduce((n, r) => n + (r.coming ?? 0), 0))
  type Added = { name: string; title: string; by: string; error: string }
  let target = $state(''), sending = $state(false), added = $state.raw<Added[]>([]), hot = $state(false)
  async function files(l?: FileList | null) {
    if (!l?.length || sending) return
    const f = new FormData()
    for (const x of l) f.append('file', x)
    sending = true
    added = []
    try {
      const r = await fetch('/api/v1/add?folder=' + (target || folders[0]?.id), { method: 'POST', body: f }), v = await r.json()
      if (!r.ok) throw new Error(v.error)
      added = v
      setTimeout(load, 1500)
    } catch (e) { notes.say((e as Error).message) } finally { sending = false }
  }
  const songs = (r: Request) => (over.ask = { title: r.name, text: r.missing.map((w) => (w.artist ? w.artist + ' - ' : '') + w.title).join('\n'), button: 'Copy the list', run: async () => { await navigator.clipboard.writeText(r.missing.map((w) => (w.artist ? w.artist + ' - ' : '') + w.title).join('\n')); notes.say('Copied') } })
</script>

{#snippet face(n: string)}<span class="face" aria-hidden="true" style="background:{tint(n)}">{n[0]?.toUpperCase()}</span>{/snippet}

{#if !me.owner}<p class="empty">Only the owner of this server can open this page.</p>{:else}
<header class="head" style="flex-wrap:wrap"><div><h1>This server</h1><p style="color:#d0d0d0">Only the owner sees this page. Grooly does not show the owner what other people play.</p></div><a class="p" href="/settings"><Icon name="back" size={22} />Back to settings</a></header>
<Tabs label="Server" tabs={[['People', 'People'], ['Requests', waiting.length ? `Requests (${waiting.length})` : 'Requests'], ['Folders', 'Music folders'], ['Tidy', 'Tidy up'], ['Server', 'Server']]} value={tab} pick={(k) => router.go('/server?tab=' + k, true)} />
{#if error}<p class="err" role="alert">{error}</p>{/if}
{#if s?.scan.running}<Reading done={s.scan.done} all={s.scan.all} online={s.onlineDetails} tidy={s.tidy === 'on'} />{#if tab === 'Folders' && s.scan.folder}<p class="small soft cut">Now reading {s.scan.folder}</p>{/if}{/if}

{#if tab === 'People'}
  <ul class="cards many">{#each users as u (u.id)}
    <li class="panel">{@render face(u.name)}<span style="flex:1;min-width:180px"><b>{u.name}{u.id === me.user?.id ? ' (you)' : ''}</b><span class="small soft" style="display:block">{about[u.role]}</span></span>
      <label><span class="hid">Role of {u.name}</span><select class="in" style="height:44px" value={u.role} onchange={(e) => edit(u, { role: e.currentTarget.value as User['role'] })}>{#each roles as [k, t]}<option value={k}>{t}</option>{/each}</select></label>
      {#if u.id !== me.user?.id}<button type="button" class="i" style="width:44px;height:44px" aria-label="More for {u.name}" aria-haspopup="menu" onclick={(e) => over.open(e, [{ icon: 'lock', label: 'Give a new password', run: () => (over.ask = { title: `New password for ${u.name}`, text: 'It signs them out everywhere.', field: 'New password', secret: true, button: 'Save', run: async (v) => { await post(`/users/${u.id}/password`, { new: v }); notes.say('Password changed') } }) }, { icon: 'trash', label: 'Remove', run: () => (over.ask = { title: `Remove ${u.name}?`, text: 'Their playlists, favourites, history and requests are deleted for good. Music files stay.', button: 'Remove', run: async () => { await del('/users/' + u.id); load() } }) }])}><Icon name="more" /></button>{/if}
      {#if u.role !== 'owner' && folders.length > 1}<fieldset><legend class="small soft">Folders {u.name} can use</legend>{#each folders as f (f.id)}<label class="tick"><input type="checkbox" checked={!closed(u).includes(f.id)} onchange={(e) => edit(u, { closed: e.currentTarget.checked ? closed(u).filter((x) => x !== f.id) : [...closed(u), f.id] })}>{f.path.split(/[\\/]/).filter(Boolean).pop()}</label>{/each}</fieldset>{/if}</li>{/each}</ul>
  {#if adding}<form class="panel form" onsubmit={addUser}><h2>Add a person</h2><label>Name<input class="in" required maxlength="40" autocomplete="off" bind:value={nu.name}></label><label>First password<input class="in" type="password" required minlength="8" autocomplete="new-password" bind:value={nu.password}><span class="small soft">At least 8 characters. They can change it.</span></label><label>Role<select class="in" bind:value={nu.role}>{#each roles as [k, t]}<option value={k}>{t}: {about[k]}</option>{/each}</select></label>{#if uerr}<p class="err" role="alert">{uerr}</p>{/if}<div class="row"><button class="p solid">Add</button><button type="button" class="p" onclick={() => (adding = false)}>Cancel</button></div></form>
  {:else}<div><button type="button" class="p" onclick={() => (adding = true)}><Icon name="plus" size={22} />Add a person</button></div>{/if}
{:else if tab === 'Requests'}
  {#if s}<div style="border-bottom:1px solid rgba(255,255,255,.12)"><Switch title="Approve requests by themselves" sub="Off: you decide each one. On: members’ requests go straight ahead, up to 50 songs a week for each person, and still appear here." on={s.autoApprove} set={(v) => act(() => put('/server', { autoApprove: v }))} />
    <Switch title="List the songs of links" sub="Reads song names, artists, lengths and cover pictures from the public pages of Spotify and YouTube Music. No music is taken. These pages are not official services: they can stop working, and the terms of Spotify and YouTube may not allow it." on={s.linkSongs} set={(v) => act(() => put('/server', { linkSongs: v }))} />
    <Downloads {folders} changed={load} /></div>{/if}
  <section class="sec"><h2>Waiting for you</h2>{#if !waiting.length}<p class="soft">Nothing is waiting.</p>{/if}<ol class="cards">{#each waiting as r (r.id)}<li class="panel">{@render face(r.by)}<span style="flex:1;min-width:200px"><b>{r.name}</b><span class="small soft" style="display:block">{r.by} · {r.source} · {many(r.total, 'song')}, {r.here} already here</span></span><button type="button" class="f" onclick={() => songs(r)}>See songs</button><button type="button" class="f solid" onclick={() => act(() => post(`/requests/${r.id}/approve`), 'Approved')}>Approve</button><button type="button" class="f" onclick={() => (over.ask = { title: `Decline “${r.name}”?`, field: `Tell ${r.by} why (you can leave this empty)`, button: 'Decline', run: async (v) => { await post(`/requests/${r.id}/decline`, { reason: v }); load() } })}>Decline</button></li>{/each}</ol></section>
  <section class="sec"><h2>Needs files</h2><p class="soft">{coming ? `${many(coming, 'song')} ${coming === 1 ? 'is' : 'are'} being downloaded. ` : ''}{missing - coming ? `${many(missing - coming, 'song')} in ${many(needs.length, 'approved request')} ${missing - coming === 1 ? 'waits' : 'wait'} for a file.` : coming ? '' : 'No approved request is waiting for a file.'} Use music you have the right to use, such as bought songs or your own CDs.</p>
    <ol class="cards">{#each needs as r (r.id)}<li class="panel"><Mosaic covers={r.covers} size={56} /><span style="flex:1;min-width:200px"><b>{r.name}</b><span class="small soft" style="display:block">{r.by} · {r.here} of {r.total} ready{r.coming ? ` · ${r.coming} being downloaded` : ''}</span></span><button type="button" class="f" onclick={() => songs(r)}>See {many(r.missing.length, 'song')}</button></li>{/each}</ol>
    {#if folders.length}<label class="drop" class:hot ondragover={(e) => { e.preventDefault(); hot = true }} ondragleave={() => (hot = false)} ondrop={(e) => { e.preventDefault(); hot = false; files(e.dataTransfer?.files) }}><Icon name="into" size={30} /><span style="flex:1;min-width:220px"><b style="font-size:17px">{sending ? 'Adding…' : 'Drop music files here, or choose them'}</b><span class="small soft" style="display:block">Grooly puts each song under Artist and Album, and completes the requests waiting for it. It never replaces a file.</span></span><span class="p" aria-hidden="true">Choose files</span><input class="hid" type="file" multiple accept="audio/*,.flac,.m4a,.opus,.wma" disabled={sending} onchange={(e) => { files(e.currentTarget.files); }}></label>
      {#if folders.length > 1}<label class="row small">Put new music in<select class="in" style="height:44px;width:auto;max-width:100%" bind:value={target}>{#each folders as f}<option value={f.id}>{f.path}</option>{/each}</select></label>{/if}{:else}<p class="soft">Add a music folder first.</p>{/if}
    {#if added.length}<ul class="list" role="status">{#each added as a}<li class="r"><Icon name={a.error ? 'x' : 'check'} /><span style="min-width:0"><b class="cut" style="display:block">{a.error ? a.name : a.title}</b><span class="small" class:err={!!a.error} class:soft={!a.error}>{a.error || a.by}</span></span></li>{/each}</ul>{/if}</section>
  {#if lately.length}<section class="sec"><h2>Lately</h2><ol class="list">{#each lately as r (r.id)}<li class="r"><Mosaic covers={r.covers} /><span style="flex:1;min-width:0"><b class="cut" style="display:block">{r.name}</b><span class="small soft">{r.by} · {many(r.total, 'song')} · {day(r.created)}{r.auto ? ' · approved by itself' : ''}</span></span><span class="num">{r.state === 'ready' ? 'Ready' : 'Declined'}</span></li>{/each}</ol></section>{/if}
{:else if tab === 'Folders'}
  <div class="two"><section class="sec"><h2>Your folders</h2>{#if !folders.length}<p class="soft">None yet. Add the first one here.</p>{/if}<ul class="cards">{#each folders as f (f.id)}<li class="panel"><Icon name="folder" size={30} /><span style="flex:1;min-width:200px"><b style="overflow-wrap:anywhere">{f.path}</b><span class="small soft" style="display:block">{f.scanned ? many(f.songs, 'file') : 'Being read for the first time'}{f.missing ? ` · ${f.missing} missing` : ''}</span></span>
    <label><span class="hid">Language of this folder</span><select class="in" style="height:44px" value={f.lang} onchange={(e) => act(() => put('/folders/' + f.id, { lang: e.currentTarget.value }), 'Saved')}>{#each languages as l}<option value={l}>{l || 'Mixed languages'}</option>{/each}</select></label>
    <button type="button" class="f" onclick={() => (over.ask = { title: 'Remove this folder from Grooly?', text: `${f.path}\n\nYour files are not touched. Its songs disappear from Grooly until you add the folder again; plays and playlists are kept.`, button: 'Remove', run: async () => { await del('/folders/' + f.id); load() } })}>Remove</button></li>{/each}</ul></section>
  <section class="sec"><h2>Add a music folder</h2><form class="panel form" onsubmit={addFolder}><p class="soft">Grooly only reads it. If most songs are in one language, choose it: many files do not say.</p>
    <label>Folder<div class="row" style="flex-wrap:nowrap;gap:10px"><input class="in" required placeholder="/music or D:\Music" bind:value={path}><button type="button" class="f" onclick={() => open(path)}>Browse</button></div></label>
    {#if disk}<div class="disk"><button type="button" class="r pick" disabled={!disk.path} onclick={() => open(disk!.up)}><Icon name="back" />Up</button>{#each disk.folders as d (d.path)}<button type="button" class="r pick" onclick={() => open(d.path)}><Icon name="folder" /><span class="cut">{d.name}</span></button>{/each}</div>{/if}
    <label>Language<select class="in" bind:value={lang}>{#each languages as l}<option value={l}>{l || 'Mixed languages'}</option>{/each}</select></label>
    {#if ferr}<p class="err" role="alert">{ferr}</p>{/if}<div><button class="p solid" disabled={!path.trim()}>Add folder</button></div></form></section></div>
{:else if tab === 'Tidy'}{#if s}<Tidy on={s.onlineCovers} look={s.covers} facesOn={s.onlineFaces} faces={s.faces} reload={load} />{/if}
{:else if s}{@const t = s.totals}
  <dl class="sums">{#each [[t.songs.toLocaleString('en'), 'songs'], [t.albums.toLocaleString('en'), 'albums'], [t.artists.toLocaleString('en'), 'artists'], [long(t.ms), 'of music'], [(t.bytes / 1e9).toFixed(1) + ' GB', 'on the drive']] as [n, w]}<div class="panel"><dd>{n}</dd><dt>{w}</dt></div>{/each}</dl>
  {@const c = s.copies}
  <section class="panel small-files"><div><h2>Smaller files for phones</h2><p style="color:#d0d0d0;margin-top:10px">Grooly makes a smaller copy when someone asks for one, and keeps it so the next play starts at once. Your music files are never changed.</p>
      <p class="row" style="gap:12px;margin-top:14px;flex-wrap:nowrap"><Icon name={c.ready ? 'check' : 'x'} size={22} /><span>{!c.ready ? 'ffmpeg was not found. Put this free program in a folder called “ffmpeg” beside Grooly, and open this page again.' : c.making ? `Making ${many(c.making, 'copy', 'copies')} now.` : 'Ready. ffmpeg was found on this computer.'}</span></p></div>
    {#if c.ready || c.count}<div><p class="kept"><b>Kept copies</b><span class="num">{gb(c.used)} of {c.limit} GB</span></p><span class="track wide" role="img" aria-label="{Math.round((c.used / c.limit / 1073741824) * 100)} percent full"><span style="width:{Math.min(100, (c.used / c.limit / 1073741824) * 100)}%"></span></span>
      <div class="row" style="gap:10px;margin-top:18px"><button type="button" class="f" aria-haspopup="menu" onclick={(e) => over.open(e, [2, 5, 10, 20, 50, 100].map((n) => ({ icon: 'folder', label: `Up to ${n} GB`, on: n === c.limit, run: () => copies({ limit: n }) })))}>Change the limit</button><button type="button" class="f" disabled={!c.count} onclick={() => empty(c)}>Empty</button></div></div>{/if}</section>
  <div class="two">{#if c.ready}<section class="sec"><h2>Smaller files</h2><div><Switch title="Offer smaller files" sub="People choose a quality in their own settings" on={c.offer} set={(offer) => copies({ offer })} />
      {#if c.offer}<div class="set"><span style="flex:1"><b>Highest quality on offer</b><span class="small soft" style="display:block">{quality[c.highest]}{c.highest === 'original' ? '' : '. Nobody gets larger files than this'}</span></span><button type="button" class="f" aria-haspopup="menu" aria-label="Change the highest quality" onclick={(e) => over.open(e, (Object.keys(quality) as Quality[]).map((q) => ({ icon: 'disc', label: quality[q], on: q === c.highest, run: () => copies({ highest: q }) })))}>Change</button></div>
      <div class="set"><span style="flex:1"><b>At the same time</b><span class="small soft" style="display:block">{many(c.most, 'song')}. More needs a faster computer</span></span><button type="button" class="f" aria-haspopup="menu" aria-label="Change how many at the same time" onclick={(e) => over.open(e, [1, 2, 3, 4, 6, 8].map((n) => ({ icon: 'disc', label: many(n, 'song'), on: n === c.most, run: () => copies({ most: n }) })))}>Change</button></div>{/if}</div></section>{/if}
    <section class="sec"><h2>Volume</h2><div>{#if s.volume.ready}<Switch title="Measure how loud songs are" sub="Needed for even volume and for skipping silence. Runs once for each song, when nobody is listening. It only reads your files." on={s.volume.on} set={(v) => act(() => put('/server', { measure: v }))} />
      {#if s.volume.on}{@const v = s.volume}<div class="set"><span style="flex:1;min-width:0" role="status"><b>Measured: {v.done.toLocaleString('en')} of {v.all.toLocaleString('en')}</b><span class="small soft" style="display:block">{v.problem || (v.done >= v.all ? 'New songs are measured after each scan' : v.paused ? 'Paused' : v.waiting ? 'Waiting until nobody is listening' : v.running ? 'Running quietly. Songs that already say how loud they are keep that.' : 'Goes on after the next scan')}</span><span class="track"><span style="width:{v.all ? (100 * v.done) / v.all : 0}%"></span></span></span>{#if v.running}<button type="button" class="f" onclick={() => act(() => del('/volume'))}>Pause</button>{:else if v.done < v.all}<button type="button" class="f" onclick={() => act(() => post('/volume'))}>{v.paused ? 'Continue' : 'Start now'}</button>{/if}</div>{/if}
      {:else}<div class="set"><span style="flex:1"><b>Measuring needs ffmpeg</b><span class="small soft" style="display:block">This free program was not found on the server. Put it in a folder called “ffmpeg” beside Grooly, and open this page again.</span></span></div>{/if}</div></section>
    <section class="sec"><h2>Library</h2><div><div class="set"><span style="flex:1"><b>Look for changes</b><span class="small soft" style="display:block">{s.scan.running ? 'Running now' : s.scan.at ? `Last time: ${new Date(s.scan.at).toLocaleString('en-GB', { dateStyle: 'medium', timeStyle: 'short' })}. ${s.scan.new} new, ${s.scan.changed} changed, ${s.scan.missing} missing` : 'Also runs every hour'}</span></span><button type="button" class="f" disabled={s.scan.running} onclick={() => act(() => post('/scan'))}>Look now</button></div>
      <Switch title="Look for missing lyrics online" sub="Sends the title, artist and length of a song to lrclib.net when someone opens its lyrics" on={s.onlineLyrics} set={(v) => act(() => put('/server', { onlineLyrics: v }))} />
      <div class="set"><span style="flex:1"><b>YouTube playlist links</b><span class="small soft" style="display:block">{s.googleKey ? 'A Google key is saved' : s.linkSongs ? 'They are read without a key. A free Google key (YouTube Data API) helps when that fails' : 'Needs your own free Google key (YouTube Data API)'}</span></span>{#if s.googleKey}<button type="button" class="f" onclick={() => act(() => put('/server', { googleKey: '' }), 'Key removed')}>Remove</button>{/if}<button type="button" class="f" onclick={() => (over.ask = { title: 'Google key', text: 'It stays on this server and is never shown again.', field: 'Key', secret: true, button: 'Save', run: async (v) => { await put('/server', { googleKey: v }); load() } })}>{s.googleKey ? 'Replace' : 'Add'}</button></div></div></section>
    <section class="sec"><h2>Speakers and TVs</h2><div><Switch title="Members and children may use them from outside" sub="They are the Google Cast speakers where this server is. Off, members and children can use them only on the home network. You always can, and guests never can." on={s.speakersAway} set={(v) => act(() => put('/server', { speakersAway: v }))} /></div></section>
    <section class="sec"><h2>Safety</h2><div><div class="set"><span style="flex:1"><b>Backup</b><span class="small soft" style="display:block">Accounts, playlists, history and requests in one file. Keep it private. Music is not included.</span></span><a class="f open" href="/api/v1/backup" download>Download</a></div><div class="set"><span style="flex:1"><b>Version</b><span class="small soft" style="display:block">Grooly {s.version}</span></span></div></div></section></div>
  {#if s.scan.problems?.length}<details class="panel"><summary>{many(s.scan.problems.length, 'problem')} in the last look</summary><ul class="small soft" style="overflow-wrap:anywhere">{#each s.scan.problems as p}<li>{p}</li>{/each}</ul></details>{/if}
{/if}{/if}

<style>
  .cards { list-style: none; margin: 0; padding: 0; display: flex; flex-direction: column; gap: 10px }
  .cards > li { display: flex; align-items: center; gap: 14px; flex-wrap: wrap }
  .many { display: grid; grid-template-columns: repeat(auto-fill, minmax(min(560px, 100%), 1fr)); gap: 14px }
  .many > li { align-content: center }
  b { font-size: 16px; line-height: 22px; font-weight: 500 }
  .face { width: 48px; height: 48px; border-radius: 50%; display: flex; align-items: center; justify-content: center; font-size: 19px; font-weight: 700; flex: none }
  .form { display: flex; flex-direction: column; gap: 18px; width: 100%; max-width: 920px }
  .form label { display: flex; flex-direction: column; gap: 8px; font-size: 15px; font-weight: 500 }
  .form .small { font-weight: 400 }
  fieldset { border: 0; margin: 0; padding: 0; width: 100%; display: flex; gap: 4px 20px; flex-wrap: wrap }
  .tick { display: flex; align-items: center; gap: 10px; min-height: 44px; font-size: 15px; cursor: pointer }
  .tick input { width: 20px; height: 20px; accent-color: #fff }
  .small-files { display: grid; grid-template-columns: minmax(0, 1fr) minmax(0, 1fr); gap: 28px 72px; align-items: center; padding: 28px 30px }
  .kept { display: flex; justify-content: space-between; gap: 14px }
  .wide { height: 10px !important; border-radius: 5px !important }
  @media (max-width: 1000px) { .small-files { grid-template-columns: minmax(0, 1fr); padding: 22px 20px } }
  .track { display: block; height: 6px; border-radius: 3px; background: rgba(255,255,255,.16); overflow: hidden; margin-top: 12px }
  .track span { display: block; height: 100%; background: #fff; transition: width .4s }
  .drop { display: flex; align-items: center; gap: 18px; flex-wrap: wrap; border-radius: 18px; border: 1px dashed rgba(255,255,255,.42); padding: 22px 24px; cursor: pointer }
  .drop { position: relative }
  .drop:focus-within { outline: 2px solid #fff; outline-offset: 3px }
  .hot { background: rgba(255,255,255,.1) }
  .disk { max-height: 300px; overflow: auto; border: 1px solid rgba(255,255,255,.14); border-radius: 12px; padding: 6px }
  .pick { width: 100%; min-height: 44px; border: 0; background: none; color: #fff; font: 400 15px Roboto, system-ui, sans-serif; text-align: left; cursor: pointer }
  .sums { margin: 0; display: grid; grid-template-columns: repeat(auto-fit, minmax(150px, 1fr)); gap: 14px }
  dd { margin: 0; font-size: 30px; line-height: 38px; font-weight: 900 }
  dt { color: #c4c4c4 }
  .open { display: inline-flex; align-items: center; text-decoration: none }
  summary { cursor: pointer; font-weight: 500 }
</style>
