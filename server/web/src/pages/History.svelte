<script lang="ts">
  import { dayName, del, get, long, midnight, type Song } from '../api'
  import { notes, over, player, trying } from '../state.svelte'
  import Icon from '../parts/Icon.svelte'
  import SongRow from '../parts/SongRow.svelte'
  type Heard = { id: string; at: number; device: string; song: Song }
  let list = $state.raw<Heard[]>([]), end = $state(false), q = $state(''), error = $state(''), n = 0
  async function load(fresh: boolean) {
    const me = ++n
    try {
      const l = await get<Heard[]>(`/history?limit=100&q=${encodeURIComponent(q.trim())}${fresh ? '' : '&before=' + list[list.length - 1].at}`)
      if (me !== n) return
      list = fresh ? l : [...list, ...l]
      end = l.length < 100
      error = ''
    } catch (e) { error = (e as Error).message }
  }
  $effect(() => { q; over.edited; const t = setTimeout(() => load(true), q ? 200 : 0); return () => clearTimeout(t) })
  const days = $derived.by(() => { const m = new Map<number, Heard[]>(); for (const h of list) { const d = midnight(h.at); if (!m.has(d)) m.set(d, []); m.get(d)!.push(h) } return [...m] })
  const forget = async (h: Heard) => { if (await trying(() => del('/history/' + h.id))) list = list.filter((x) => x !== h) }
  const clear = () => (over.ask = { title: 'Clear your history?', text: 'Your plays, stats and mixes start again from nothing. This cannot be undone. Favourites and playlists stay.', button: 'Clear history', run: async () => { await del('/history'); list = []; notes.say('History cleared') } })
</script>

<header class="head" style="flex-wrap:wrap"><div><h1>History</h1><p style="color:#d0d0d0">Everything you played, on every device.</p></div><div class="row" style="gap:8px"><label class="find"><Icon name="search" size={20} /><span class="hid">Find in history</span><input type="search" placeholder="Find in history" bind:value={q}></label><button type="button" class="i" style="width:48px;height:48px" aria-label="More" aria-haspopup="menu" onclick={(e) => over.open(e, [{ icon: 'trash', label: 'Clear history', run: clear }])}><Icon name="more" /></button></div></header>
{#if error}<p class="empty" role="alert">{error}</p>{/if}
{#each days as [d, l] (d)}
  <section class="sec"><div class="row" style="align-items:baseline"><h2>{dayName(d)}</h2><span class="small soft">{long(l.reduce((t, h) => t + h.song.ms, 0))}</span></div>
    <ol class="list">{#each l as h (h.id)}<SongRow song={h.song} album note="{new Date(h.at).toLocaleTimeString('en-GB', { hour: '2-digit', minute: '2-digit' })} · {h.device}" play={() => player.start([h.song], 0, { title: 'History', href: '/history', kind: 'list' })} more={[{ icon: 'x', label: 'Remove from history', run: () => forget(h) }]} />{/each}</ol></section>
{/each}
{#if end && !list.length}<p class="empty">{q ? 'Nothing found.' : 'Songs you play appear here.'}</p>{/if}
{#if !end && list.length}<button type="button" class="p" style="width:auto;align-self:center;margin-inline:0" onclick={() => load(false)}>Show older</button>{/if}

<style>
  .find { display: flex; align-items: center; gap: 10px; height: 48px; border-radius: 24px; background: #1d1d1d; padding: 0 18px }
  .find:focus-within { outline: 2px solid #fff }
  input { border: 0; background: none; color: #fff; font: 500 15px Roboto, system-ui, sans-serif; width: 170px; outline: 0 }
</style>
