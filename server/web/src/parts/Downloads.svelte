<script lang="ts">
  // How approved songs are downloaded, where they go and what they are called.
  import { get, many, post, put, type Disk, type Fetching, type Folder } from '../api'
  import { notes, trying } from '../state.svelte'
  import { example, everyHours } from '../requests'
  import Icon from './Icon.svelte'
  import Switch from './Switch.svelte'
  let { folders, changed }: { folders: Folder[]; changed: () => void } = $props()
  let d = $state.raw<Fetching | null>(null), error = $state(''), updating = $state(false)
  let choosing = $state(false), path = $state(''), disk = $state.raw<Disk | null>(null), perr = $state('')
  const formats = [['mp3', 'MP3', 'Plays everywhere, also in old cars and players. Converted, so files are larger, not better'], ['opus', 'Opus', 'Small files, kept exactly as YouTube has them. Some old players cannot play them'], ['m4a', 'M4A', 'Kept as YouTube has it. For older Apple devices']] as const
  const names = [['artist', 'Main artist - Title'], ['artists', 'All artists - Title'], ['number', 'Number and title']] as const
  const trees = [['none', 'No folders'], ['person', 'By person'], ['request', 'By request'], ['artist', 'By artist'], ['album', 'By artist and album']] as const

  const load = () => get<Fetching>('/downloads').then((s) => { d = s; error = '' }).catch((e) => (error = e.message))
  load()
  $effect(() => { const t = setInterval(load, d?.moving.running ? 1000 : 10000); return () => clearInterval(t) })
  const set = async (o: Record<string, unknown>) => { const s = await trying(() => put<Fetching>('/downloads', o)); if (s) d = s; else load(); return !!s }
  const apart = $derived(folders.find((f) => f.id === d?.apart)), others = $derived(folders.filter((f) => f.id !== d?.apart)), goes = $derived(folders.find((f) => f.id === d?.folder))
  const separate = $derived(!!d?.apart && d.apart === d.folder)
  const mine = $derived(!separate && goes ? goes : others[0]), way = $derived(separate ? 'apart' : d?.inside ? 'inside' : 'mine')
  let naming = $state(false), inside = $state('Downloads')
  const under = (root: string, name: string) => root.replace(/[\\/]$/, '') + (root.includes('\\') ? '\\' : '/') + name
  async function within(name: string) {
    perr = ''
    try { d = await put<Fetching>('/downloads', { folder: mine.id, inside: name }); naming = false; notes.say('New songs go to ' + d.root) } catch (e) { perr = (e as Error).message }
  }
  async function make(p: string) {
    perr = ''
    try { d = await put<Fetching>('/downloads', { apart: p }); choosing = false; disk = null; notes.say('New songs go to ' + p); changed() } catch (e) { perr = (e as Error).message }
  }
  const browse = (p: string) => get<Disk>('/disk?path=' + encodeURIComponent(p)).then((x) => { disk = x; path = x.path; perr = '' }).catch((e) => (perr = e.message))
  function downloads() { naming = false; perr = ''; if (apart) set({ folder: apart.id }); else { choosing = true; path = d?.offered ?? '' } }
  async function move() { const s = await trying(() => post<Fetching>('/downloads/move')); if (s) d = s }
  async function update() {
    updating = true
    const had = d?.version
    const r = await trying(() => post<{ version: string }>('/downloads/update'))
    updating = false
    if (r) notes.say(r.version === had ? 'yt-dlp is already the newest' : `yt-dlp ${r.version} is in use`)
    load()
  }
</script>

{#snippet pills(label: string, l: readonly (readonly [string | number, string, ...string[]])[], value: string | number, key: string)}<div class="tabs" role="group" aria-label={label}>{#each l as [k, t]}<button type="button" class="f" aria-pressed={value === k} onclick={() => set({ [key]: k })}>{t}</button>{/each}</div>{/snippet}

<Switch title="Download approved songs" sub="Finds each approved song on YouTube Music and saves its sound to your music folder, with names and cover. YouTube’s terms do not allow this without permission, and copying music can be against the law where you live. Use it only for music you may copy." on={!!d?.on} set={(on) => set({ on })} />
{#if error}<p class="err" role="alert">{error}</p>{/if}
{#if d}{@const s = d}
  {#if s.on && s.problem && !s.until}<p class="panel row" role="status" style="flex-wrap:nowrap;margin:14px 0;line-height:24px"><Icon name="alert" size={26} /><span>{s.problem}</span></p>{/if}
  <section class="block"><div><h3>Where new songs go</h3><p class="small soft">Downloads, and files you add for a request</p></div>
    <div class="ways" role="group" aria-label="Where new songs go">
      <button type="button" class="way" aria-pressed={way === 'inside'} disabled={!others.length} onclick={() => { choosing = false; perr = ''; inside = d?.inside || 'Downloads'; naming = true }}><Icon name="folder" size={26} /><span><b>A folder inside my music folder</b><span class="small soft">{way === 'inside' ? s.root : mine ? under(mine.path, 'Downloads') : 'No other music folder'}</span></span></button>
      <button type="button" class="way" aria-pressed={separate} onclick={downloads}><Icon name="into" size={26} /><span><b>A separate folder</b><span class="small soft">{apart ? apart.path : 'Outside your collection, which can then stay read-only. In Docker it needs a volume of its own'}</span></span></button>
      <button type="button" class="way" aria-pressed={way === 'mine' && !!goes} disabled={!others.length} onclick={() => { choosing = naming = false; if (way !== 'mine') set({ folder: mine.id, inside: '' }) }}><Icon name="lib" size={26} /><span><b>Among my own songs</b><span class="small soft">{mine?.path ?? 'No other music folder'}</span></span></button></div>
    {#if naming}<form class="panel make" onsubmit={(e) => { e.preventDefault(); within(inside.trim()) }}>
        <label for="inside">Name of the folder in {mine.path}</label><input id="inside" class="in" required maxlength="80" autocomplete="off" bind:value={inside}><p class="small soft">Grooly makes it with the first song. It must be allowed to write to your music folder.</p>
        {#if perr}<p class="err" role="alert">{perr}</p>{/if}<div class="row" style="gap:10px"><button class="p solid" disabled={!inside.trim()}>Use this folder</button><button type="button" class="p" onclick={() => (naming = false)}>Cancel</button></div></form>{/if}
    {#if choosing}<form class="panel make" onsubmit={(e) => { e.preventDefault(); make(path) }}><p class="small" style="color:#ddd">Choose an empty folder beside your collection, not inside it. With Docker or CasaOS, first add the folder to the app’s volumes, for example as /downloads, and let Grooly write to it.</p>
        <label for="apart">Folder</label><div class="row" style="flex-wrap:nowrap;gap:10px"><input id="apart" class="in" required placeholder="/downloads" autocomplete="off" bind:value={path}><button type="button" class="f" onclick={() => browse(path)}>Browse</button></div>
        {#if disk}<div class="disk"><button type="button" class="r pick" disabled={!disk.path} onclick={() => browse(disk!.up)}><Icon name="back" />Up</button>{#each disk.folders as x (x.path)}<button type="button" class="r pick" onclick={() => browse(x.path)}><Icon name="folder" /><span class="cut">{x.name}</span></button>{/each}</div>{/if}
        {#if perr}<p class="err" role="alert">{perr}</p>{/if}<div class="row" style="gap:10px"><button class="p solid" disabled={!path.trim()}>Use this folder</button><button type="button" class="p" onclick={() => { choosing = false; disk = null }}>Cancel</button></div></form>{/if}
    {#if !separate && others.length > 1}<div class="row small"><label for="dlf">Put them in</label><select id="dlf" class="in" style="height:44px;width:auto;max-width:100%" value={s.folder} onchange={(e) => set({ folder: e.currentTarget.value })}>{#each others as f (f.id)}<option value={f.id}>{f.path}</option>{/each}</select></div>{/if}
    {#if s.moving.running}<div class="panel" role="status"><b>Moving songs: {s.moving.done} of {s.moving.all}</b><span class="track"><span style="width:{(100 * s.moving.done) / Math.max(1, s.moving.all)}%"></span></span></div>
    {:else if s.elsewhere && goes}<div class="panel row"><div style="flex:1;min-width:220px"><b>{many(s.elsewhere, 'downloaded song is', 'downloaded songs are')} in another place</b><p class="small soft">Move {s.elsewhere === 1 ? 'it' : 'them'} to {s.root}, with the new names. Playlists and play counts stay. Only songs that Grooly put there for requests are moved.</p></div><button type="button" class="p" onclick={move}>Move {many(s.elsewhere, 'song')}</button></div>{/if}
    {#if s.moving.problem && !s.moving.running}<p class="err" role="alert">{s.moving.problem}</p>{/if}
  </section>
  <section class="block"><div><h3>What files are called</h3><p class="small soft">For new songs. Files that are here keep their names</p></div>
    <div class="set wrap"><span class="words"><b>File name</b></span>{@render pills('File name', names, s.names, 'names')}</div>
    <div class="set wrap"><span class="words"><b>Folders inside</b></span>{@render pills('Folders inside', trees, s.tree, 'tree')}</div>
    <div class="set wrap"><span class="words"><b>Kind of file</b><span class="small soft">{formats.find(([k]) => k === s.format)?.[2]}</span></span>{@render pills('Kind of file', formats, s.format, 'format')}</div>
    <Switch title="Put lyrics and genre in the files" sub="So other players show them too. Grooly sends the song’s name and artist to LRCLIB and MusicBrainz, and not every song has them" on={s.extras} set={(extras) => set({ extras })} />
    {#if goes}<p class="panel like"><span class="small soft">It will look like this</span><span>{example(s, s.root)}</span></p>{/if}</section>
  <section class="block"><div><h3>Playlists that grow</h3><p class="small soft">Grooly can look at a requested playlist again and get the songs that were added. You switch it on for each request.</p></div>
    <div class="set wrap"><span class="words"><b>Look for new songs</b><span class="small soft">{everyHours(s.hours).replace(/^e/, 'E').replace(/^o/, 'O')}. Looking more often could get this server blocked</span></span>{@render pills('Look for new songs', [[1, 'Every hour'], [6, 'Every 6 hours'], [24, 'Once a day']], s.hours, 'hours')}</div>
    <div class="set wrap"><span class="words"><b>Most songs a week</b><span class="small soft">For each automatic playlist. More than that waits for you</span></span>{@render pills('Most songs a week', [[20, '20'], [50, '50'], [100, '100'], [500, '500']], s.weekly, 'weekly')}</div></section>
  <section class="block"><h3>People and requests</h3><div>
    <div class="set wrap"><span class="words"><b>Who can play these songs</b><span class="small soft">Everyone. {separate ? 'To hide this folder from somebody, untick it for them on the People page' : 'With a separate folder you can choose people'}</span></span><a class="f open" href="/server?tab=People">People</a></div>
    <Switch title="Tell people when something changes" sub="A short message when their request is approved, rejected or ready" on={s.tell} set={(tell) => set({ tell })} />
    <Switch title="Archive finished requests" sub="After 7 days. Songs and playlists stay" on={s.archive} set={(archive) => set({ archive })} /></div></section>
  <section class="block"><h3>The program that downloads</h3><div class="set wrap"><span class="words"><b>yt-dlp{s.version ? ' ' + s.version : ''}</b><span class="small soft">Free. YouTube changes often: update it when downloads stop working</span></span><button type="button" class="f" disabled={updating || s.updating} onclick={update}>{updating || s.updating ? 'Updating…' : 'Update'}</button></div></section>
{/if}

<style>
  b { font-size: 16px; line-height: 22px; font-weight: 500 }
  h3 { font-size: 20px; line-height: 28px; font-weight: 700 }
  .block { display: flex; flex-direction: column; gap: 14px; padding: 30px 0 26px; border-top: 1px solid rgba(255,255,255,.12) }
  .words { flex: 1; min-width: min(260px, 100%); display: flex; flex-direction: column }
  .wrap { flex-wrap: wrap; border-top: 0; padding: 4px 0; min-height: 56px }
  .ways { display: grid; grid-template-columns: repeat(auto-fit, minmax(min(280px, 100%), 1fr)); gap: 14px }
  .way { display: flex; align-items: center; gap: 16px; text-align: left; min-height: 92px; padding: 16px 20px; border-radius: 18px; border: 2px solid transparent; background: #1d1d1d; color: #fff; font: inherit; cursor: pointer }
  .way span { min-width: 0; overflow-wrap: anywhere }
  .way .small { display: block }
  .way[aria-pressed=true] { border-color: #fff }
  .way:hover { background: #262626 }
  .way:disabled { opacity: .5; cursor: default }
  .make { display: flex; flex-direction: column; gap: 14px }
  .disk { max-height: 260px; overflow: auto; border: 1px solid rgba(255,255,255,.14); border-radius: 12px; padding: 6px }
  .pick { width: 100%; min-height: 44px; border: 0; background: none; color: #fff; font: 400 15px Roboto, system-ui, sans-serif; text-align: left; cursor: pointer }
  .track { display: block; height: 6px; border-radius: 3px; background: rgba(255,255,255,.16); overflow: hidden; margin-top: 12px }
  .track span { display: block; height: 100%; background: #fff; transition: width .4s }
  .like { display: flex; flex-direction: column; gap: 4px; overflow-wrap: anywhere }
  .open { display: inline-flex; align-items: center; text-decoration: none }
</style>
