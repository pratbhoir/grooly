<script lang="ts">
  import { get, long, many, type Album, type Song } from '../api'
  import { likes, me, over, player, type Choice } from '../state.svelte'
  import Card from '../parts/Card.svelte'
  import Cover from '../parts/Cover.svelte'
  import Glow from '../parts/Glow.svelte'
  import Head from '../parts/Head.svelte'
  import Icon from '../parts/Icon.svelte'
  import Load from '../parts/Load.svelte'
  import Songs from '../parts/Songs.svelte'
  let { id }: { id: string } = $props()
  type V = { album: Album; songs: Song[] }
  const more = (a: Album) => get<{ albums: Album[] }>('/artists/' + a.artistId).then((r) => r.albums.filter((x) => x.id !== a.id).slice(0, 7)).catch(() => [])
</script>

<Glow {id} />
<Load path="/albums/{id}" again={over.joined}>{#snippet show(v: V)}
  {@const a = v.album}{@const from = { title: a.name, href: '/album/' + a.id, kind: 'album' }}{@const here = player.from?.href === from.href && !!player.song}
  <header class="hero">
    <div class="pic"><Cover {id} size="100%" r={12} lazy={false} shadow /></div>
    <div class="say"><p>Album</p><h1 class="big">{a.name}</h1>
      <p class="row" style="gap:6px 12px">{#if a.artistId !== '0'}<a href="/artist/{a.artistId}" style="font-weight:700;text-decoration:none">{a.artist}</a>{/if}<span style="color:#ddd">{a.year ? a.year + ' · ' : ''}{many(v.songs.length, 'song')}, {long(v.songs.reduce((n, s) => n + s.ms, 0))}</span></p>
      <div class="row" style="gap:10px"><button type="button" class="p solid" onclick={() => (here ? player.toggle() : player.start(v.songs, 0, from, false))}><Icon name={here && player.playing ? 'pause' : 'play'} size={22} />{here && player.playing ? 'Pause' : 'Play'}</button><button type="button" class="p" onclick={() => player.shuffled(v.songs, from)}><Icon name="shuffle" size={22} />Shuffle</button>
        {#if !me.guest}<button type="button" class="i b" aria-label={likes.is(a) ? 'Remove from favourites' : 'Add to favourites'} aria-pressed={likes.is(a)} onclick={() => likes.toggle(a, 'albums')}><Icon name={likes.is(a) ? 'heartf' : 'heart'} /></button><button type="button" class="i b" aria-label="Add the album to a playlist" onclick={() => (over.adding = v.songs.map((s) => s.id))}><Icon name="plus" /></button>{/if}
        <button type="button" class="i b" aria-label="More" aria-haspopup="menu" onclick={(e) => over.open(e, [{ icon: 'queue', label: 'Play next', run: () => player.add(v.songs, true) }, { icon: 'plus', label: 'Add to the queue', run: () => player.add(v.songs, false) }, ...(me.owner ? [{ icon: 'edit', label: 'Edit details', line: true, run: () => (over.edit = v.songs) }, { icon: 'search', label: 'Update details', run: () => (over.update = { songs: v.songs, name: a.name }) }, { icon: 'image', label: 'Change the cover', run: () => (over.art = a) }, { icon: 'join', label: 'Join with another album', run: () => (over.join = { kind: 'album', of: a }) }] as Choice[] : [])])}><Icon name="more" /></button></div>
    </div>
  </header>
  <Songs songs={v.songs} {from} numbers art={false} plays sub={(s) => (s.artist === a.artist ? '' : s.artist)} />
  {#if a.artistId !== '0'}{#await more(a) then l}{#if l.length}<section class="sec"><Head title="More from {a.artist}" more="Artist page" href="/artist/{a.artistId}" /><div class="g s">{#each l as x (x.id)}<Card href="/album/{x.id}" title={x.name} sub={x.year ? String(x.year) : ''}>{#snippet art()}<Cover id={x.id} size="100%" r={8} />{/snippet}</Card>{/each}</div></section>{/if}{/await}{/if}
{/snippet}</Load>

<style>
  .hero { display: flex; gap: 40px; align-items: center; padding-top: 32px }
  .pic { width: clamp(180px, 24vw, 300px); flex: none }
  .say { display: flex; flex-direction: column; gap: 14px; min-width: 0 }
  h1 { font-size: clamp(34px, 5.4vw, 80px) }
  .b { width: 48px; height: 48px }
  @media (max-width: 760px) { .hero { padding-top: 0 } .pic { width: min(260px, 70vw); align-self: center } }
</style>
