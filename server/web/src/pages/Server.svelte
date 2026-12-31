<script lang="ts">
  import { del, get, long, many, post, put, type Folder, type Scan, type User } from '../api'
  import { me, notes, over, router, trying } from '../state.svelte'
  import Downloads from '../parts/Downloads.svelte'
  import Icon from '../parts/Icon.svelte'
  import LookNow from '../parts/LookNow.svelte'
  import Switch from '../parts/Switch.svelte'
  import Tabs from '../parts/Tabs.svelte'
  import Reading from '../parts/Reading.svelte'
  import Tidy, { type Look } from '../parts/Tidy.svelte'
  import Who from '../parts/Who.svelte'
  type S = { version: string; totals: { songs: number; albums: number; artists: number; ms: number; bytes: number; missing: number }; scan: Scan; autoApprove: boolean; onlineLyrics: boolean; onlineCovers: boolean; covers: Look; onlineFaces: boolean; faces: Look; volume: Volume; copies: Copies; speakersAway: boolean; googleKey: boolean; linkSongs: boolean; onlineDetails: boolean; tidy: string }
  type Volume = { ready: boolean; on: boolean; running: boolean; paused: boolean; waiting: boolean; done: number; all: number; problem: string }
  type Copies = { ready: boolean; offer: boolean; highest: Quality; most: number; limit: number; used: number; count: number; making: number }
  type Quality = 'original' | 'high' | 'normal' | 'saving'
  const quality = { original: 'Original', high: 'High', normal: 'Normal', saving: 'Saving' }
  const gb = (n: number) => (n < 1e8 ? `${Math.round(n / 1048576)} MB` : `${(n / 1073741824).toFixed(1)} GB`)
  const copies = (o: Partial<{ offer: boolean; highest: Quality; most: number; limit: number }>) => act(() => put('/server', { copies: o }))
  const empty = (c: Copies) => (over.ask = { title: 'Empty the kept copies?', text: `This frees ${gb(c.used)}. Your music files stay. Grooly makes a copy again when someone asks for it.`, button: 'Empty', run: async () => { await del('/copies'); load() } })
  type T = 'People' | 'Folders' | 'Downloads' | 'Tidy' | 'Server'
  const asked = $derived(new URLSearchParams(router.path.split('?')[1] ?? '').get('tab') as T | null)
  const tab = $derived<T>(asked ?? 'People')
  let s = $state.raw<S | null>(null), users = $state.raw<User[]>([]), folders = $state.raw<Folder[]>([]), error = $state('')
  async function load() {
    try { [s, users, folders] = await Promise.all([get<S>('/server'), get<User[]>('/users'), get<Folder[]>('/folders')]); error = '' } catch (e) { error = (e as Error).message }
  }
  if (me.owner) load()
  $effect(() => { if (!me.owner) return; const t = setInterval(load, s?.scan.running || s?.covers.running || s?.faces.running ? 1500 : s?.volume.running ? 4000 : 15000); return () => clearInterval(t) })
  const act = async (f: () => Promise<unknown>, done?: string) => { await trying(f, done); await load() }
  const roles = [['owner', 'Owner'], ['member', 'Member'], ['child', 'Child'], ['guest', 'Guest']] as const
  const about = { owner: 'Runs the server', member: 'Own playlists, history and requests', child: 'Like a member; requests always wait for you', guest: 'Can only listen' }
  const languages = ['', 'English', 'Hindi', 'Punjabi', 'Marathi', 'Tamil', 'Telugu', 'Bengali', 'Gujarati', 'Kannada', 'Malayalam', 'Urdu', 'Haryanvi', 'Bhojpuri', 'Spanish', 'French', 'German', 'Italian', 'Portuguese', 'Russian', 'Japanese', 'Korean', 'Chinese', 'Arabic', 'Turkish', 'Persian']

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
</script>

{#if !me.owner}<p class="empty">Only the owner of this server can open this page.</p>{:else}
<header class="head" style="flex-wrap:wrap"><div><h1>This server</h1><p style="color:#d0d0d0">Only the owner sees this page. Grooly does not show the owner what other people play.</p></div><a class="p" href="/settings"><Icon name="back" size={22} />Back to settings</a></header>
<Tabs label="Server" tabs={[['People', 'People'], ['Folders', 'Music folders'], ['Downloads', 'Downloads'], ['Tidy', 'Tidy up'], ['Server', 'Server']]} value={tab} pick={(k) => router.go('/server?tab=' + k, true)} />
{#if error}<p class="err" role="alert">{error}</p>{/if}
{#if s?.scan.running && !s.scan.quiet}<Reading done={s.scan.done} all={s.scan.all} online={s.onlineDetails} tidy={s.tidy === 'on'} />{#if tab === 'Folders' && s.scan.folder}<p class="small soft cut">Now reading {s.scan.folder}</p>{/if}{/if}

{#if tab === 'People'}
  <ul class="cards many">{#each users as u (u.id)}
    <li class="panel"><Who name={u.name} size={48} /><span style="flex:1;min-width:180px"><b>{u.name}{u.id === me.user?.id ? ' (you)' : ''}</b><span class="small soft" style="display:block">{about[u.role]}</span></span>
      <label><span class="hid">Role of {u.name}</span><select class="in" style="height:44px" value={u.role} onchange={(e) => edit(u, { role: e.currentTarget.value as User['role'] })}>{#each roles as [k, t]}<option value={k}>{t}</option>{/each}</select></label>
      {#if u.id !== me.user?.id}<button type="button" class="i" style="width:44px;height:44px" aria-label="More for {u.name}" aria-haspopup="menu" onclick={(e) => over.open(e, [{ icon: 'lock', label: 'Give a new password', run: () => (over.ask = { title: `New password for ${u.name}`, text: 'It signs them out everywhere.', field: 'New password', secret: true, button: 'Save', run: async (v) => { await post(`/users/${u.id}/password`, { new: v }); notes.say('Password changed') } }) }, { icon: 'trash', label: 'Remove', run: () => (over.ask = { title: `Remove ${u.name}?`, text: 'Their playlists, favourites, history and requests are deleted for good. Music files stay.', button: 'Remove', run: async () => { await del('/users/' + u.id); load() } }) }])}><Icon name="more" /></button>{/if}
      {#if u.role !== 'owner' && folders.length > 1}<fieldset><legend class="small soft">Folders {u.name} can use</legend>{#each folders as f (f.id)}<label class="tick"><input type="checkbox" checked={!closed(u).includes(f.id)} onchange={(e) => edit(u, { closed: e.currentTarget.checked ? closed(u).filter((x) => x !== f.id) : [...closed(u), f.id] })}>{f.path.split(/[\\/]/).filter(Boolean).pop()}</label>{/each}</fieldset>{/if}</li>{/each}</ul>
  {#if adding}<form class="panel form" onsubmit={addUser}><h2>Add a person</h2><label>Name<input class="in" required maxlength="40" autocomplete="off" bind:value={nu.name}></label><label>First password<input class="in" type="password" required minlength="8" autocomplete="new-password" bind:value={nu.password}><span class="small soft">At least 8 characters. They can change it.</span></label><label>Role<select class="in" bind:value={nu.role}>{#each roles as [k, t]}<option value={k}>{t}: {about[k]}</option>{/each}</select></label>{#if uerr}<p class="err" role="alert">{uerr}</p>{/if}<div class="row"><button class="p solid">Add</button><button type="button" class="p" onclick={() => (adding = false)}>Cancel</button></div></form>
  {:else}<div><button type="button" class="p" onclick={() => (adding = true)}><Icon name="plus" size={22} />Add a person</button></div>{/if}
{:else if tab === 'Folders'}
  {#if !s?.scan.running || s.scan.quiet}<LookNow begun={load} done={load} problems />{/if}
  <div class="two"><section class="sec"><h2>Your folders</h2>{#if !folders.length}<p class="soft">None yet. Add the first one here.</p>{/if}<ul class="cards">{#each folders as f (f.id)}<li class="panel"><Icon name="folder" size={30} /><span style="flex:1;min-width:200px"><b style="overflow-wrap:anywhere">{f.path}</b><span class="small soft" style="display:block">{f.scanned ? many(f.songs, 'file') : 'Being read for the first time'}{f.missing ? ` · ${f.missing} missing` : ''}</span></span>
    <label><span class="hid">Language of this folder</span><select class="in" style="height:44px" value={f.lang} onchange={(e) => act(() => put('/folders/' + f.id, { lang: e.currentTarget.value }), 'Saved')}>{#each languages as l}<option value={l}>{l || 'Mixed languages'}</option>{/each}</select></label>
    <button type="button" class="f" onclick={() => (over.ask = { title: 'Remove this folder from Grooly?', text: `${f.path}\n\nYour files are not touched. Its songs disappear from Grooly until you add the folder again; plays and playlists are kept.`, button: 'Remove', run: async () => { await del('/folders/' + f.id); load() } })}>Remove</button></li>{/each}</ul></section>
  <section class="sec"><h2>Add a music folder</h2><form class="panel form" onsubmit={addFolder}><p class="soft">Grooly only reads it. If most songs are in one language, choose it: many files do not say.</p>
    <label>Folder<div class="row" style="flex-wrap:nowrap;gap:10px"><input class="in" required placeholder="/music or D:\Music" bind:value={path}><button type="button" class="f" onclick={() => open(path)}>Browse</button></div></label>
    {#if disk}<div class="disk"><button type="button" class="r pick" disabled={!disk.path} onclick={() => open(disk!.up)}><Icon name="back" />Up</button>{#each disk.folders as d (d.path)}<button type="button" class="r pick" onclick={() => open(d.path)}><Icon name="folder" /><span class="cut">{d.name}</span></button>{/each}</div>{/if}
    <label>Language<select class="in" bind:value={lang}>{#each languages as l}<option value={l}>{l || 'Mixed languages'}</option>{/each}</select></label>
    {#if ferr}<p class="err" role="alert">{ferr}</p>{/if}<div><button class="p solid" disabled={!path.trim()}>Add folder</button></div></form></section></div>
{:else if tab === 'Downloads'}
  <section class="sec"><div><h2>New songs and requests</h2><p class="soft">These are the settings. The requests themselves are under <a href="/requests">Requests</a> in the main menu.</p></div>{#if s}<div>
    <Switch title="Approve requests by themselves" sub="Off: you decide each one. On: members’ requests go straight ahead, up to 50 songs a week for each person, and still appear under Requests." on={s.autoApprove} set={(v) => act(() => put('/server', { autoApprove: v }))} />
    <Switch title="List the songs of links" sub="Reads song names, artists, lengths and cover pictures from the public pages of Spotify and YouTube Music. No music is taken. These pages are not official services: they can stop working, and the terms of Spotify and YouTube may not allow it." on={s.linkSongs} set={(v) => act(() => put('/server', { linkSongs: v }))} />
    <Downloads {folders} changed={load} /></div>{/if}</section>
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
    <section class="sec"><h2>Looking things up online</h2><div><Switch title="Look for missing lyrics online" sub="Sends the title, artist and length of a song to lrclib.net when someone opens its lyrics" on={s.onlineLyrics} set={(v) => act(() => put('/server', { onlineLyrics: v }))} />
      <div class="set"><span style="flex:1"><b>YouTube playlist links</b><span class="small soft" style="display:block">{s.googleKey ? 'A Google key is saved' : s.linkSongs ? 'They are read without a key. A free Google key (YouTube Data API) helps when that fails' : 'Needs your own free Google key (YouTube Data API)'}</span></span>{#if s.googleKey}<button type="button" class="f" onclick={() => act(() => put('/server', { googleKey: '' }), 'Key removed')}>Remove</button>{/if}<button type="button" class="f" onclick={() => (over.ask = { title: 'Google key', text: 'It stays on this server and is never shown again.', field: 'Key', secret: true, button: 'Save', run: async (v) => { await put('/server', { googleKey: v }); load() } })}>{s.googleKey ? 'Replace' : 'Add'}</button></div></div></section>
    <section class="sec"><h2>Speakers and TVs</h2><div><Switch title="Members and children may use them from outside" sub="They are the Google Cast speakers where this server is. Off, members and children can use them only on the home network. You always can, and guests never can." on={s.speakersAway} set={(v) => act(() => put('/server', { speakersAway: v }))} /></div></section>
    <section class="sec"><h2>Safety</h2><div><div class="set"><span style="flex:1"><b>Backup</b><span class="small soft" style="display:block">Accounts, playlists, history and requests in one file. Keep it private. Music is not included.</span></span><a class="f open" href="/api/v1/backup" download>Download</a></div><div class="set"><span style="flex:1"><b>Version</b><span class="small soft" style="display:block">Grooly {s.version}</span></span></div></div></section></div>
{/if}{/if}

<style>
  .cards { list-style: none; margin: 0; padding: 0; display: flex; flex-direction: column; gap: 10px }
  .cards > li { display: flex; align-items: center; gap: 14px; flex-wrap: wrap }
  .many { display: grid; grid-template-columns: repeat(auto-fill, minmax(min(560px, 100%), 1fr)); gap: 14px }
  .many > li { align-content: center }
  b { font-size: 16px; line-height: 22px; font-weight: 500 }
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
  .disk { max-height: 300px; overflow: auto; border: 1px solid rgba(255,255,255,.14); border-radius: 12px; padding: 6px }
  .pick { width: 100%; min-height: 44px; border: 0; background: none; color: #fff; font: 400 15px Roboto, system-ui, sans-serif; text-align: left; cursor: pointer }
  .sums { margin: 0; display: grid; grid-template-columns: repeat(auto-fit, minmax(150px, 1fr)); gap: 14px }
  dd { margin: 0; font-size: 30px; line-height: 38px; font-weight: 900 }
  dt { color: #c4c4c4 }
  .open { display: inline-flex; align-items: center; text-decoration: none }
</style>
