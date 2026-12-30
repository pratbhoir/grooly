<script lang="ts">
  // Passing over many matches at once, by why they are not worth a look.
  import { get, many, put } from '../api'
  import { chosen, inside, names, type Passable } from '../choose'
  import { over, trying } from '../state.svelte'
  import { pass } from '../passing'
  import Icon from './Icon.svelte'

  let songs = $state.raw<Passable[] | null>(null), error = $state(''), busy = $state(false)
  let unlikely = $state(false), none = $state(false), all = $state(false), byFolder = $state(false), folder = $state(''), quiet = $state(false)
  const n = $derived({ unlikely: songs?.filter((s) => s.unlikely).length ?? 0, none: songs?.filter((s) => s.state === 'none').length ?? 0, all: songs?.filter((s) => s.state !== 'none').length ?? 0, folder: songs?.filter((s) => inside(s.folder, folder)).length ?? 0 })
  const folders = $derived([...new Set(songs?.map((s) => s.folder))].sort((a, b) => a.localeCompare(b)))
  const label = $derived(names(folders))
  const ids = $derived(chosen(songs ?? [], { unlikely, none, all, folder: byFolder ? folder : '' }))
  const load = () => get<{ songs: Passable[] }>('/found/passable').then((x) => { songs = x.songs; error = ''; unlikely = n.unlikely > 0; folder = folders[0] ?? '' }).catch((e) => (error = e.message))
  load()
  const shown = (el: HTMLDialogElement) => { el.showModal() }
  const close = () => (over.clean = false)
  async function run(e: SubmitEvent) {
    e.preventDefault()
    if (busy || !ids.length) return
    busy = true
    const hush = byFolder && quiet ? folder : ''
    const set = (on: boolean) => put('/found/quiet', { folder: hush, on })
    if (!hush || (await trying(() => set(true)))) {
      if (await pass(ids, false, '', hush ? () => trying(() => set(false)) : undefined)) { close(); over.edited++ }
      else if (hush) await trying(() => set(false))
    }
    busy = false
  }
</script>

{#snippet way(title: string, sub: string, count: number, on: boolean, set: (on: boolean) => void)}
  <label class="way" class:on class:off={!count}><input type="checkbox" checked={on} disabled={!count} onchange={(e) => set(e.currentTarget.checked)}><span class="say"><b>{title}</b><span class="small soft">{sub}</span></span><b class="sum">{count.toLocaleString('en')}</b></label>
{/snippet}

<dialog use:shown onclose={close} aria-labelledby="clean-title">
  <form onsubmit={run}>
    <div class="top"><h2 id="clean-title">Clean up suggestions</h2><button type="button" class="i" style="width:44px;height:44px" aria-label="Close" onclick={close}><Icon name="x" /></button></div>
    <p class="small soft">Choose what you do not want to go through. No file and no detail changes.</p>
    {#if error}<p class="err" role="alert">{error}</p><div><button type="button" class="f" onclick={load}>Try again</button></div>
    {:else if !songs}<p class="soft" role="status">Loading…</p>
    {:else if !songs.length}<p class="soft">Nothing is waiting, so there is nothing to clean up.</p>
    {:else}
      {@render way('Probably not your song', 'Length differs by more than 20 seconds', n.unlikely, unlikely, (x) => (unlikely = x))}
      {@render way('No match found', 'Nothing to choose for these', n.none, none, (x) => (none = x))}
      <div class="way" class:on={byFolder}>
        <input type="checkbox" id="clean-folder" bind:checked={byFolder}>
        <span class="say"><label for="clean-folder"><b>From one folder</b></label><select class="in" aria-label="Folder" title={folder} bind:value={folder} onchange={() => (byFolder = true)}>{#each folders as f (f)}<option value={f}>{label(f)}</option>{/each}</select></span>
        <b class="sum">{n.folder.toLocaleString('en')}</b>
      </div>
      {@render way('Everything waiting', 'All suggestions to check', n.all, all, (x) => (all = x))}
      <label class="also small" class:off={!byFolder}><input type="checkbox" disabled={!byFolder} checked={byFolder && quiet} onchange={(e) => (quiet = e.currentTarget.checked)}>Also never suggest for new songs in this folder</label>
    {/if}
    <div class="row" style="justify-content:flex-end;gap:10px"><button type="button" class="f" onclick={close}>{songs?.length ? 'Cancel' : 'Close'}</button>{#if songs?.length}<button class="f solid" disabled={busy || !ids.length}>{ids.length ? `Skip ${many(ids.length, 'song')}` : 'Skip'}</button>{/if}</div>
  </form>
</dialog>

<style>
  dialog { border: 1px solid rgba(255,255,255,.12); background: #1d1d1d; color: #fff; font-family: Roboto, system-ui, sans-serif; padding: 24px; width: min(520px, calc(100vw - 24px)); max-height: 92dvh; border-radius: 22px; box-sizing: border-box; overflow: auto }
  dialog::backdrop { background: rgba(0,0,0,.65) }
  form { display: flex; flex-direction: column; gap: 12px }
  .top { display: flex; align-items: center; justify-content: space-between; gap: 12px }
  h2 { font-size: 22px; line-height: 30px }
  .way { display: flex; align-items: center; gap: 14px; min-height: 60px; padding: 8px 14px; border-radius: 12px; border: 1px solid rgba(255,255,255,.22); box-sizing: border-box }
  label { cursor: pointer }
  .way.on { border-color: #fff }
  .off { opacity: .5; cursor: default }
  .say { flex: 1; min-width: 0; display: flex; flex-direction: column }
  b { font-weight: 500; font-size: 15px; line-height: 21px }
  .sum { font-weight: 700; font-variant-numeric: tabular-nums }
  @media (max-width: 760px) { dialog { padding: 18px } .way { gap: 12px; padding: 8px 12px } }
  select { height: 40px; font-size: 14px; margin: 6px 0 4px; max-width: 320px }
  input[type=checkbox] { width: 20px; height: 20px; accent-color: #fff; margin: 0; flex: none }
  .also { display: flex; align-items: center; gap: 10px; min-height: 44px; padding-left: 14px }
</style>
