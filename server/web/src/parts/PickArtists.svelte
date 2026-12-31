<script lang="ts">
  // Choosing favourite artists from the ones that are here.
  import { get, many, post, type Artist } from '../api'
  import { likes, notes, trying } from '../state.svelte'
  import Face from './Face.svelte'
  import Icon from './Icon.svelte'
  import Sheet from './Sheet.svelte'
  let { close, saved }: { close: () => void; saved: () => void } = $props()
  const STEP = 60
  let list = $state.raw<Artist[]>([]), q = $state(''), end = $state(true), busy = $state(true), error = $state(''), n = 0
  let was = $state.raw<string[] | null>(null), on = $state<string[]>([])
  get<Artist[]>('/artists?by=liked&limit=200').then((l) => { was = l.map((a) => a.id); on = [...was] }, (e) => (error = e.message))
  async function load(more = false) {
    const mine = ++n, t = q.trim()
    busy = true
    try {
      const l = await get<Artist[]>(t ? `/artists?limit=${STEP}&q=${encodeURIComponent(t)}` : `/artists?by=yours&limit=${STEP}&skip=${more ? list.length : 0}`)
      if (mine !== n) return
      list = more ? [...list, ...l.filter((a) => !list.some((x) => x.id === a.id))] : l
      end = !!t || l.length < STEP
      error = ''
    } catch (e) { if (mine === n) error = (e as Error).message } finally { if (mine === n) busy = false }
  }
  $effect(() => { q; const t = setTimeout(() => load(), q ? 200 : 0); return () => clearTimeout(t) })
  const flip = (id: string) => (on = on.includes(id) ? on.filter((x) => x !== id) : [...on, id])
  let saving = $state(false)
  async function send(add: string[], drop: string[]) {
    await post('/artists/likes', { on: add, off: drop })
    for (const id of add) likes.set[id] = true
    for (const id of drop) likes.set[id] = false
    saved()
  }
  async function save() {
    const add = on.filter((x) => !was!.includes(x)), drop = was!.filter((x) => !on.includes(x))
    if (!add.length && !drop.length) return close()
    saving = true
    const ok = await trying(() => send(add, drop).then(() => true))
    saving = false
    if (!ok) return
    close()
    notes.say(on.length ? `Saved. ${many(on.length, 'artist')} in your favourites.` : 'Saved. No artists chosen.', { label: 'Undo', run: () => trying(() => send(drop, add)) })
  }
</script>

<Sheet title="Choose artists you like" sub="They become your favourites, and Grooly makes a first list from them. You can change this at any time." wide {close}>
  <label><span class="hid">Find an artist</span><input class="in" type="search" placeholder="Find an artist" autocomplete="off" bind:value={q}></label>
  <div class="faces">
    {#each list as a (a.id)}<button type="button" aria-pressed={on.includes(a.id)} disabled={!was} onclick={() => flip(a.id)}><span class="pic"><Face of={a} size="100%" /><span class="tick"><Icon name="check" size={20} /></span></span><span class="name">{a.name}</span></button>{/each}
    {#if error}<p class="all err" role="alert">{error}</p>{:else if !list.length && !busy}<p class="all soft">{q.trim() ? 'No artist here has that name.' : 'There are no artists here yet.'}</p>{/if}
    {#if !end && list.length}<button type="button" class="p all more" disabled={busy} onclick={() => load(true)}>Show more</button>{/if}
  </div>
  <div class="foot"><span class="soft" role="status">{on.length ? `${on.length} chosen` : 'None chosen yet'}</span><button type="button" class="p" onclick={close}>Cancel</button><button type="button" class="p solid" disabled={!was || saving} onclick={save}>Save</button></div>
</Sheet>

<style>
  .in::placeholder { color: #a6a6a6; opacity: 1 }
  .faces { display: grid; grid-template-columns: repeat(auto-fill, minmax(112px, 1fr)); gap: 14px 10px; align-content: start; height: min(480px, 50dvh); overflow: auto; margin: 0 -10px; padding: 8px 10px; flex: 0 1 auto }
  .faces > button:not(.p) { border: 0; background: none; color: #fff; font: 500 15px/20px Roboto, system-ui, sans-serif; border-radius: 16px; padding: 10px 4px; cursor: pointer; display: flex; flex-direction: column; align-items: center; gap: 10px; min-width: 0 }
  .faces > button:not(.p):hover { background: rgba(255,255,255,.08) }
  .pic { position: relative; width: 92px; border-radius: 50%; display: block }
  .name { max-width: 100%; overflow-wrap: anywhere; display: -webkit-box; -webkit-line-clamp: 2; line-clamp: 2; -webkit-box-orient: vertical; overflow: hidden }
  .tick { position: absolute; right: -2px; bottom: -2px; width: 32px; height: 32px; border-radius: 50%; background: #fff; color: #0f0f0f; display: none; place-items: center; box-shadow: 0 0 0 4px #1d1d1d }
  [aria-pressed=true] .pic { box-shadow: 0 0 0 3px #1d1d1d, 0 0 0 6px #fff }
  [aria-pressed=true] .tick { display: grid }
  .all { grid-column: 1 / -1 }
  .more { justify-self: center; padding: 0 22px }
  .foot { display: flex; flex-wrap: wrap; gap: 10px; align-items: center }
  .foot .soft { flex: 1 1 140px }
  .foot .p { padding: 0 22px; justify-content: center }
  @media (max-width: 520px) { .foot .soft { flex-basis: 100% } .foot .p { flex: 1 } }
</style>
