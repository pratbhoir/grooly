<script lang="ts">
  // The owner joins other albums or artists into this one.
  import { get, many, post, type Album, type Artist } from '../api'
  import { notes, over, router } from '../state.svelte'
  import Cover from './Cover.svelte'
  import Face from './Face.svelte'
  import Icon from './Icon.svelte'
  type X = (Album | Artist) & { artist?: string; year?: number }
  const { kind, of: a } = over.join! as { kind: 'album' | 'artist'; of: X }
  const albums = kind === 'album'
  let q = $state(a.name.replace(/\([^()]*\)|\[[^\[\]]*\]/g, '').trim() || a.name), found = $state.raw<X[]>([]), picked = $state.raw<X[]>([]), error = $state(''), busy = $state(false), looked = $state(false)
  const shown = (el: HTMLDialogElement) => { el.showModal() }
  const list = $derived([...picked, ...found.filter((x) => x.id !== a.id && !picked.some((p) => p.id === x.id))])
  $effect(() => {
    const now = q.trim()
    if (!now) { found = []; return }
    const t = setTimeout(() => get<{ albums: X[]; artists: X[] }>('/search?limit=30&q=' + encodeURIComponent(now)).then((r) => { if (now === q.trim()) { found = (albums ? r.albums : r.artists) ?? []; looked = true; error = '' } }).catch((e) => (error = e.message)), 200)
    return () => clearTimeout(t)
  })
  const flip = (x: X) => (picked = picked.some((p) => p.id === x.id) ? picked.filter((p) => p.id !== x.id) : [...picked, x])
  async function join() {
    busy = true
    try {
      await post(albums ? '/joins' : '/artistjoins', { to: a.id, from: picked.map((x) => x.id) })
      notes.say(`Joined into ${a.name}`)
      over.join = null
      over.joined++
      router.go(`/${kind}/${a.id}`)
    } catch (e) { error = (e as Error).message } finally { busy = false }
  }
</script>

<dialog use:shown onclose={() => (over.join = null)} aria-label="Join {kind}s into {a.name}">
  <div class="head"><h2>Join with another {kind}</h2><button type="button" class="i" style="width:44px;height:44px" aria-label="Close" onclick={() => (over.join = null)}><Icon name="x" /></button></div>
  <p class="soft" style="line-height:24px">The {kind}s you choose become part of “{a.name}” for everyone. Files are not changed, and you can split them again on the server page.</p>
  <label><span class="hid">Find an {kind}</span><input class="in" type="search" placeholder="Find an {kind}" bind:value={q}></label>
  <ul class="list">{#each list as x (x.id)}<li><label class="r"><input type="checkbox" checked={picked.some((p) => p.id === x.id)} onchange={() => flip(x)}>{#if albums}<Cover id={x.id} size={48} />{:else}<Face of={x} />{/if}<span style="min-width:0"><span class="cut" style="display:block;font-weight:500">{x.name}</span><span class="small soft cut" style="display:block">{[x.artist, x.year || '', many(x.songs, 'song')].filter(Boolean).join(' · ')}</span></span></label></li>{:else}{#if looked}<li class="soft" style="padding:10px">No other {kind} found.</li>{/if}{/each}</ul>
  {#if error}<p class="err" role="alert">{error}</p>{/if}
  <div class="row" style="justify-content:flex-end"><button type="button" class="p" onclick={() => (over.join = null)}>Cancel</button><button type="button" class="p solid" disabled={!picked.length || busy} onclick={join}>{picked.length ? `Join ${many(picked.length + 1, kind)}` : 'Join'}</button></div>
</dialog>

<style>
  dialog, dialog :global(*) { box-sizing: border-box }
  dialog { border: 1px solid rgba(255,255,255,.12); border-radius: 22px; background: #1d1d1d; color: #fff; padding: 24px; width: min(560px, calc(100vw - 32px)); max-height: calc(100dvh - 48px); font-family: Roboto, system-ui, sans-serif }
  dialog[open] { display: flex; flex-direction: column; gap: 16px }
  dialog::backdrop { background: rgba(0,0,0,.65) }
  ul { overflow: auto; min-height: 150px; max-height: 44vh }
  li { flex: none }
  .r { cursor: pointer }
  input[type=checkbox] { width: 20px; height: 20px; accent-color: #fff; flex: none }
  .p { padding: 0 22px }
</style>
