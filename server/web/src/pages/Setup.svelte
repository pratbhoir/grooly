<script lang="ts">
  // The second step on a new server: where the music is, and what Grooly may do with its names.
  import { get, many, post, type Disk } from '../api'
  import Icon from '../parts/Icon.svelte'
  import Switch from '../parts/Switch.svelte'
  let { done }: { done: () => void } = $props()

  type Folder = { id: string; path: string; songs: number; scanned: number }
  type Scan = { running: boolean; done: number; all: number }
  let folders = $state.raw<Folder[] | null>(null), scan = $state.raw<Scan | null>(null)
  let tidy = $state(true), online = $state(false), links = $state(true), download = $state(true), fill = $state(true)
  let disk = $state.raw<Disk | null>(null), path = $state(''), error = $state(''), busy = $state(false)

  const load = () => Promise.all([get<Folder[]>('/folders'), get<Scan>('/scan')]).then(([f, s]) => { folders = f; scan = s }).catch((e) => (error = e.message))
  $effect(() => { load(); const t = setInterval(load, 1500); return () => clearInterval(t) })
  const songs = $derived(folders?.reduce((n, f) => n + f.songs, 0) ?? 0)
  const found = $derived(!scan || !folders ? 'Looking…' : scan.running ? (scan.all ? `Reading music: ${scan.done.toLocaleString('en')} of ${scan.all.toLocaleString('en')}` : 'Looking through the folder…') : `${many(songs, 'song')} found`)

  const open = (p: string) => get<Disk>('/disk?path=' + encodeURIComponent(p)).then((d) => { disk = d; path = d.path; error = '' }).catch((e) => (error = e.message))
  async function use(e: SubmitEvent) {
    e.preventDefault()
    busy = true
    error = ''
    try { await post('/firstrun/folder', { path }); disk = null; path = ''; await load() } catch (x) { error = (x as Error).message }
    busy = false
  }
  async function answer(later: boolean) {
    busy = true
    error = ''
    try { await post('/firstrun', { links, download, ...(later ? { later: true } : { tidy, online, fill: online && fill }) }); done() } catch (x) { error = (x as Error).message; busy = false }
  }
</script>

<main class="app">
  <div class="shade" aria-hidden="true"></div>
  <div class="step">
    <p class="small soft">Step 2 of 2</p>
    <h1>Set up your music</h1>
    <p class="soft">You can change all of this later under Server.</p>

    {#each folders ?? [] as f (f.id)}
      <div class="panel folder"><Icon name="folder" size={26} /><span style="flex:1;min-width:0"><b>{f.path}</b><span class="small soft" role="status">{found}</span></span>
        <button type="button" class="f" aria-expanded={!!disk} onclick={() => (disk ? (disk = null) : open(''))}>{disk ? 'Cancel' : 'Change'}</button></div>
    {:else}
      {#if folders}<div class="panel folder"><Icon name="folder" size={26} /><span style="flex:1;min-width:0"><b>No music folder yet</b><span class="small soft">Choose where your music is.</span></span>
        <button type="button" class="f" aria-expanded={!!disk} onclick={() => (disk ? (disk = null) : open(''))}>{disk ? 'Cancel' : 'Choose'}</button></div>{/if}
    {/each}
    {#if disk}
      <form class="panel browse" onsubmit={use}>
        <label>Folder<input class="in" required placeholder="/music or D:\Music" bind:value={path}></label>
        <div class="disk">{#if disk.path}<button type="button" class="r pick" onclick={() => open(disk!.up)}><Icon name="back" />Up</button>{/if}{#each disk.folders as d (d.path)}<button type="button" class="r pick" onclick={() => open(d.path)}><Icon name="folder" /><span class="cut">{d.name}</span></button>{/each}</div>
        <div><button class="f solid" disabled={busy || !path.trim()}>Use this folder</button></div>
      </form>
    {/if}

    <div>
      <Switch title="Tidy up names" sub="Removes website names and “320Kbps” from what Grooly shows. Your files are not changed. No internet needed." on={tidy} set={(v) => (tidy = v)} />
      <Switch title="Find missing details, covers and lyrics online" sub="Sends song names, artists, albums and lengths to lrclib.net and musicbrainz.org, and fetches covers from the Cover Art Archive. Never your files." on={online} set={(v) => (online = v)} />
    </div>
    {#if online}
      <fieldset class="panel">
        <legend class="hid">What may be changed</legend>
        <label><input type="radio" name="fill" checked={fill} onchange={() => (fill = true)}><span><b>Fill empty and junk fields when the match is sure</b><span class="small soft">Everything else waits for you</span></span></label>
        <label><input type="radio" name="fill" checked={!fill} onchange={() => (fill = false)}><span><b>Ask me before changing anything</b><span class="small soft">Every match waits in Tidy up</span></span></label>
      </fieldset>
    {/if}
    <div>
      <Switch title="List the songs of links" sub="Reads song names and covers from the public pages of Spotify and YouTube Music. These are not official services, and their terms may not allow it." on={links} set={(v) => (links = v)} />
      <Switch title="Download approved songs" sub="Gets the songs of approved requests from YouTube Music. YouTube’s terms do not allow this without permission, and copying music can be against the law where you live. Use it only for music you may copy." on={download} set={(v) => (download = v)} />
    </div>
    {#if error}<p class="err" role="alert">{error}</p>{/if}
    <div class="go"><button type="button" class="p" disabled={busy} onclick={() => answer(true)}>Do this later</button><button type="button" class="p solid" disabled={busy || !folders} onclick={() => answer(false)}>Start</button></div>
  </div>
</main>

<style>
  .app { justify-content: center; align-items: flex-start; padding: 48px 20px }
  .shade { position: absolute; inset: 0; background: radial-gradient(60% 60% at 75% 10%, #4a2358, transparent 70%), radial-gradient(60% 70% at 15% 20%, #232a63, transparent 70%); opacity: .8 }
  .step { position: relative; width: min(486px, 100%); margin: auto 0; display: flex; flex-direction: column; gap: 16px }
  .folder { display: flex; align-items: center; gap: 14px; padding: 12px 14px }
  b { display: block; font-size: 15px; line-height: 21px; font-weight: 500; overflow-wrap: anywhere }
  .folder .small, fieldset .small { display: block }
  .browse { display: flex; flex-direction: column; gap: 12px }
  .browse label { display: flex; flex-direction: column; gap: 8px; font-size: 15px; font-weight: 500 }
  .disk { display: flex; flex-direction: column; max-height: 240px; overflow: auto }
  .pick { border: 0; background: none; text-align: left; font: inherit; cursor: pointer; min-height: 44px; flex: none }
  fieldset { border: 0; margin: 0; display: flex; flex-direction: column; gap: 6px; min-width: 0 }
  fieldset label { display: flex; gap: 14px; align-items: center; min-height: 48px; cursor: pointer }
  input[type=radio] { width: 20px; height: 20px; accent-color: #fff; flex: none; margin: 0 }
  .go { display: flex; gap: 10px; margin-top: 8px }
  .go .p { justify-content: center; padding: 0 22px }
  .go .solid { flex: 1 }
</style>
