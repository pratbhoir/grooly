<script lang="ts">
  // Looking at a song's, album's or folder's details again, four ways.
  import { get, many, post, type Change } from '../api'
  import { notes, over, renamed, router, trying, undo } from '../state.svelte'
  import Icon from './Icon.svelte'

  const { songs, name } = over.update!
  const ids = songs.slice(0, 2000).map((s) => s.id), one = songs.length === 1
  let online = $state<boolean | null>(null), busy = $state(false)
  get<{ on: boolean }>('/found?state=none&limit=1').then((x) => (online = x.on)).catch(() => (online = false))
  const shown = (el: HTMLDialogElement) => { el.showModal() }
  const close = () => (over.update = null)

  async function reread() {
    busy = true
    if (await trying(() => post('/songs/reread', { ids }))) { await renamed(); notes.say('Read again from the file' + (one ? '' : 's')); close() }
    busy = false
  }
  async function find(replace: boolean) {
    busy = true
    if (await trying(() => post('/found/ask', { ids, replace }))) {
      close()
      if (one) over.find = songs[0]
      else notes.say(`Looking up ${many(ids.length, 'song')}`, { label: 'See them', run: () => router.go('/server?tab=Tidy&of=songs') })
    }
    busy = false
  }
  // Several songs at once: what was typed for all of them would go, so it asks first.
  function ask() {
    if (one) return back()
    close()
    over.ask = { title: `Use the files’ own details for ${many(ids.length, 'song')}?`, text: 'What you typed and what was found online is taken away. You can undo this.', button: 'Use the files’ details', run: back }
  }
  async function back() {
    busy = true
    const c = await trying(() => post<Change>('/details/reset', { ids }))
    if (c) {
      await renamed()
      if (c.id !== '0') notes.say('Showing the files’ own details', { label: 'Undo', run: () => undo(c.id) })
      else notes.say('There was nothing to take away')
      close()
    }
    busy = false
  }
</script>

{#snippet way(icon: 'file' | 'search' | 'edit' | 'back', title: string, sub: string, run: () => void, off: boolean)}
  <button type="button" class="way" disabled={busy || off} onclick={run}><Icon name={icon} size={24} /><span><b>{title}</b><span class="small soft">{sub}</span></span></button>
{/snippet}

<dialog use:shown onclose={close} aria-label="Update details">
  <div class="head"><h2>Update details</h2><button type="button" class="i" style="width:44px;height:44px" aria-label="Close" onclick={close}><Icon name="x" /></button></div>
  <p class="soft">{name} · {many(songs.length, 'song')}{#if songs.length > 2000} (the first 2,000){/if}</p>
  {@render way('file', one ? 'Read the file again' : 'Read the files again', 'Takes in tags you changed with another program. Works without the internet.', reread, false)}
  {@render way('search', 'Find missing details', 'Looks online and fills only what is empty.', () => find(false), !online)}
  {@render way('edit', 'Find and replace', 'Shows old and new. Only what you tick is changed.', () => find(true), !online)}
  {@render way('back', one ? 'Back to the file’s details' : 'Back to the files’ details', 'Takes away what you typed and what was found online.', ask, false)}
  {#if online === false}<p class="small soft">Finding details online is off. <a href="/server?tab=Tidy&of=songs" onclick={close}>Switch it on under Tidy up</a>.</p>{/if}
  <p class="small soft">Your music files are not changed.</p>
</dialog>

<style>
  dialog { border: 1px solid rgba(255,255,255,.12); background: #1d1d1d; color: #fff; font-family: Roboto, system-ui, sans-serif; padding: 24px; width: min(480px, calc(100vw - 24px)); border-radius: 22px; box-sizing: border-box; overflow: auto }
  dialog[open] { display: flex; flex-direction: column; gap: 10px }
  dialog::backdrop { background: rgba(0,0,0,.65) }
  .way { display: flex; gap: 14px; align-items: center; text-align: left; padding: 12px 14px; border-radius: 14px; border: 0; background: rgba(255,255,255,.08); color: #fff; cursor: pointer; font: inherit; min-height: 64px }
  .way:hover:not(:disabled) { background: rgba(255,255,255,.14) }
  .way:disabled { opacity: .45; cursor: default }
  .way b { display: block; font-weight: 500; font-size: 16px; line-height: 22px }
  .way span span { display: block }
</style>
