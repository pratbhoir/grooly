<script lang="ts">
  import { del, long, many, post, put, type Item, type Playlist, type Song } from '../api'
  import { me, notes, over, player, router, trying } from '../state.svelte'
  import Glow from '../parts/Glow.svelte'
  import Icon from '../parts/Icon.svelte'
  import Load from '../parts/Load.svelte'
  import Mosaic from '../parts/Mosaic.svelte'
  import SongRow from '../parts/SongRow.svelte'
  let { id }: { id: string } = $props()
  type V = { playlist: Playlist; items: Item[] }
  let again = $state(0), editing = $state(false)
  const act = async (f: () => Promise<unknown>) => { await trying(f); again++; me.refresh() }
  const songs = (v: V) => v.items.map((i) => i.song).filter((s): s is Song => !!s)
  const rename = (p: Playlist) => (over.ask = { title: 'Rename playlist', field: 'Name', value: p.name, button: 'Save', run: async (v) => { await put('/playlists/' + id, { name: v }); again++; me.refresh() } })
  const remove = (p: Playlist) => (over.ask = { title: `Delete “${p.name}”?`, text: 'The playlist cannot be brought back. The songs stay in your library.', button: 'Delete', run: async () => { await del('/playlists/' + id); await me.refresh(); router.go('/library?tab=Playlists', true); notes.say('Playlist deleted') } })
  const move = (v: V, i: number, d: number) => { const l = v.items, to = i + d; if (to < 0 || to >= l.length) return; act(() => post(`/playlists/${id}/move`, { item: l[i].id, before: d < 0 ? l[to].id : (l[to + 1]?.id ?? '0') })) }
</script>

<Load path="/playlists/{id}" {again}>{#snippet show(v: V)}
  {@const p = v.playlist}{@const l = songs(v)}{@const from = { title: p.name, href: '/playlist/' + id, kind: 'playlist' }}
  <Glow id={p.covers[0]} />
  <header class="hero"><div class="pic"><Mosaic covers={p.covers} size="100%" r={12} /></div><div style="display:flex;flex-direction:column;gap:14px;min-width:0"><p>Playlist</p><h1 class="big">{p.name}</h1><p style="color:#ddd">{many(v.items.length, 'song')}, {long(l.reduce((n, s) => n + s.ms, 0))}{v.items.length > l.length ? ` · ${v.items.length - l.length} on the way` : ''}</p>
    <div class="row" style="gap:10px"><button type="button" class="p solid" disabled={!l.length} onclick={() => player.start(l, 0, from, false)}><Icon name="play" size={22} />Play</button><button type="button" class="p" disabled={!l.length} onclick={() => player.shuffled(l, from)}><Icon name="shuffle" size={22} />Shuffle</button>
      <button type="button" class="i" style="width:48px;height:48px" aria-label="More" aria-haspopup="menu" onclick={(e) => over.open(e, [{ icon: 'queue', label: 'Play next', run: () => player.add(l, true) }, { icon: 'plus', label: 'Add to the queue', run: () => player.add(l, false) }, { icon: 'save', label: 'Add all to a playlist', run: () => (over.adding = l.map((s) => s.id)) }, { icon: 'sort', line: true, label: editing ? 'Stop changing order' : 'Change order', run: () => (editing = !editing) }, { icon: 'up', label: p.pinned ? 'Unpin' : 'Pin to the top', run: () => act(() => put('/playlists/' + id, { pinned: !p.pinned })) }, { icon: 'edit', label: 'Rename', run: () => rename(p) }, { icon: 'trash', label: 'Delete playlist', run: () => remove(p) }])}><Icon name="more" /></button></div></div></header>
  {#if editing}<div class="row"><p class="soft" style="flex:1">Use the arrows to move songs.</p><button type="button" class="f" onclick={() => (editing = false)}>Done</button></div>{/if}
  <ol class="list">
    {#each v.items as it, i (it.id)}
      <div class="line" role="presentation">
        {#if editing}<div class="arrows"><button type="button" class="i" aria-label="Move up" disabled={i === 0} onclick={() => move(v, i, -1)}><Icon name="up" size={20} /></button><button type="button" class="i" aria-label="Move down" disabled={i === v.items.length - 1} onclick={() => move(v, i, 1)}><Icon name="dn" size={20} /></button></div>{/if}
        {#if it.song}<SongRow song={it.song} album play={() => player.start(l, l.indexOf(it.song!), from)} more={[{ icon: 'x', label: 'Remove from this playlist', line: true, run: () => act(() => del(`/playlists/${id}/items/${it.id}`)) }]} />
        {:else}<li class="r"><span class="hole"></span><span style="flex:1;min-width:0"><span class="cut" style="display:block;font-size:15px;line-height:21px;font-weight:500">{it.title}</span><span class="small soft">{it.artist ? it.artist + ' · ' : ''}Joins when it is in the library</span></span><button type="button" class="i" style="width:44px;height:44px" aria-label="Remove {it.title}" onclick={() => act(() => del(`/playlists/${id}/items/${it.id}`))}><Icon name="x" size={20} /></button></li>{/if}
      </div>
    {/each}
  </ol>
  {#if !v.items.length}<p class="empty">This playlist is empty. Use “Add to a playlist” on any song.</p>{/if}
{/snippet}</Load>

<style>
  .hero { display: flex; gap: 40px; align-items: center; padding-top: 32px }
  .pic { width: clamp(160px, 20vw, 240px); flex: none; display: flex }
  h1 { font-size: clamp(34px, 5vw, 72px) }
  .line { display: flex; align-items: center }
  .line > :global(li) { flex: 1; min-width: 0 }
  .arrows { display: flex }
  .arrows .i { width: 44px; height: 44px }
  .hole { width: 48px; height: 48px; border-radius: 6px; border: 1px dashed rgba(255,255,255,.4); flex: none }
</style>
