<script lang="ts">
  import { get, clock, many, tz, type Album, type Artist, type Auto, type Request, type Song } from '../api'
  import { likes, me, player, router, trying } from '../state.svelte'
  import Art from '../parts/Art.svelte'
  import Card from '../parts/Card.svelte'
  import Cover from '../parts/Cover.svelte'
  import Face from '../parts/Face.svelte'
  import Glow from '../parts/Glow.svelte'
  import Head from '../parts/Head.svelte'
  import Icon from '../parts/Icon.svelte'
  import Notice from '../parts/Notice.svelte'
  import Seek from '../parts/Seek.svelte'
  import SongRow from '../parts/SongRow.svelte'

  type Play = { song: Song }
  let autos = $state.raw<Auto[]>([]), recent = $state.raw<Album[]>([]), artists = $state.raw<Artist[]>([]), fresh = $state.raw<Album[]>([]), often = $state.raw<Song[]>([])
  let ready = $state(false), waiting = $state(0), error = $state('')
  const h = new Date().getHours()
  const hello = h < 5 ? 'Good night' : h < 12 ? 'Good morning' : h < 18 ? 'Good afternoon' : 'Good evening'
  async function load() {
    try {
      const [a, n, ar, hist, of, rq] = await Promise.all([get<Auto[]>('/autos?tz=' + tz()), get<Album[]>('/albums?by=new&limit=14'), get<Artist[]>('/artists?by=songs&limit=6'),
        me.guest ? [] : get<Play[]>('/history?limit=80'), me.guest ? [] : get<Song[]>('/songs?by=plays&limit=8'), me.owner ? get<Request[]>('/requests') : []])
      autos = a; fresh = n; artists = ar; often = of
      waiting = rq.filter((r) => !r.archived && (r.state === 'asked' || r.new || r.reported)).length
      const seen = new Set<string>()
      recent = hist.map((p) => p.song).filter((s) => s.playable && !seen.has(s.albumId) && seen.add(s.albumId)).slice(0, 7).map((s) => ({ id: s.albumId, name: s.album, artist: s.artist, artistId: s.artistId, year: s.year, songs: 0, liked: false }))
      ready = true
    } catch (e) { error = (e as Error).message }
  }
  load()
  const playAlbum = (a: Album) => trying(async () => { const r = await get<{ songs: Song[] }>('/albums/' + a.id); player.start(r.songs, 0, { title: a.name, href: '/album/' + a.id, kind: 'album' }) })
  const playAuto = (a: Auto) => trying(async () => { const r = await get<Auto>(`/autos/${encodeURIComponent(a.key)}?tz=${tz()}`); player.start(r.songs!, 0, { title: a.title, href: '/mix/' + encodeURIComponent(a.key), kind: 'playlist' }) })
  const s = $derived(player.song)
</script>

<Glow id={s?.albumId ?? fresh[0]?.id} />
<header class="head">
  <h1>{hello}{me.user ? ', ' + me.user.name : ''}</h1>
  <a class="look hide" href="/search"><Icon name="search" size={22} />Search your music</a>
  <a class="i acc" href="/settings" aria-label="Account and settings"><Icon name="user" /></a>
</header>

{#if me.owner}<Notice read={load} />{/if}

{#if waiting}<a class="panel row tell" href="/server?tab=Requests"><Icon name="into" /><span style="flex:1">{many(waiting, 'request')} for music {waiting === 1 ? 'is' : 'are'} waiting for you</span><Icon name="fwd" size={20} /></a>{/if}

{#if s}
  <section class="hero" aria-label="Playing now">
    <a href="/playing" aria-label="Open the player" style="display:flex"><Cover id={s.albumId} size="100%" r={10} lazy={false} shadow /></a>
    <div class="say">
      <p class="soft">{player.playing ? 'Playing now' : 'Continue where you stopped'}</p>
      <h2 class="big t">{s.title}</h2>
      <p style="font-size:17px;color:#e2e2e2">{s.artist} · {s.album}</p>
      <div class="time" style="max-width:420px"><span>{clock(player.time)}</span><Seek /><span>{clock(player.length)}</span></div>
      <div class="row" style="gap:10px"><button type="button" class="p solid" onclick={() => player.toggle()}><Icon name={player.playing ? 'pause' : 'play'} size={22} />{player.playing ? 'Pause' : 'Continue'}</button><a class="p" href="/playing?lyrics"><Icon name="lyrics" size={22} />Lyrics</a>
        {#if !me.guest}<button type="button" class="i" style="width:48px;height:48px" aria-label={likes.is(s) ? 'Remove from favourites' : 'Add to favourites'} onclick={() => likes.toggle(s)}><Icon name={likes.is(s) ? 'heartf' : 'heart'} /></button>{/if}</div>
    </div>
    {#if player.queue.length > player.index + 1}
      <div class="next hide"><p class="soft" style="font-size:15px;font-weight:500;margin-bottom:6px">Up next</p><ol class="list">{#each player.queue.slice(player.index + 1, player.index + 5) as q, i}<SongRow song={q} simple play={() => player.jump(player.index + 1 + i)} />{/each}</ol></div>
    {/if}
  </section>
{/if}

{#if error}<p class="empty" role="alert">{error}</p>{/if}
{#if ready && !fresh.length}
  <div class="empty"><Icon name="folder" size={48} /><h2>No music yet</h2>{#if me.owner}<p>Tell Grooly where your music is. It only reads your files, and changes one only when you ask for that.</p><button type="button" class="p solid" onclick={() => router.go('/server?tab=Folders')}>Add a music folder</button>{:else}<p>The owner has not added music yet.</p>{/if}</div>
{/if}

{#if autos.length}
  <section class="sec"><Head title="Made for you" more="See all" href="/foryou" /><div class="g m5 s">{#each autos.slice(0, 5) as a (a.key)}<Card href="/mix/{encodeURIComponent(a.key)}" title={a.title} sub={a.sub} wrap play={() => playAuto(a)}>{#snippet art()}<Art keyName={a.key} covers={a.covers} />{/snippet}</Card>{/each}</div></section>
{/if}
{#if recent.length}
  <section class="sec"><Head title="Recently played" more="History" href="/history" /><div class="g s">{#each recent as a (a.id)}<Card href="/album/{a.id}" title={a.name} sub={a.artist} play={() => playAlbum(a)}>{#snippet art()}<Cover id={a.id} size="100%" r={8} />{/snippet}</Card>{/each}</div></section>
{/if}
{#if often.length || artists.length}
  <div class="two wide">
    {#if often.length}<section class="sec"><Head title="You play these most" more="Your listening" href="/stats" /><ol class="list duo">{#each often as x, i (x.id)}<SongRow song={x} play={() => player.start(often, i, { title: 'You play these most', href: '/', kind: 'list' })} />{/each}</ol></section>{/if}
    {#if artists.length}<section class="sec"><Head title="Artists" more="See all" href="/library?tab=Artists" /><div class="faces">{#each artists as a (a.id)}<a class="c" href="/artist/{a.id}" style="align-items:center;gap:12px"><Face of={a} size={104} /><span class="cut" style="max-width:100%;font-size:15px;font-weight:500">{a.name}</span></a>{/each}</div></section>{/if}
  </div>
{/if}
{#if fresh.length}
  <section class="sec"><Head title="New in your library" more="See all" href="/library?tab=Albums&by=new" /><div class="g s">{#each fresh as a (a.id)}<Card href="/album/{a.id}" title={a.name} sub={a.artist} play={() => playAlbum(a)}>{#snippet art()}<Cover id={a.id} size="100%" r={8} />{/snippet}</Card>{/each}</div></section>
{/if}

<style>
  .look { display: flex; align-items: center; gap: 12px; width: 340px; height: 48px; padding: 0 20px; border-radius: 24px; background: rgba(255,255,255,.14); text-decoration: none; font-size: 15px; color: #e6e6e6 }
  .acc { display: none; width: 44px; height: 44px; background: rgba(255,255,255,.14) }
  .tell { text-decoration: none; background: rgba(255,255,255,.12); font-weight: 500; flex-wrap: nowrap }
  .hero { display: grid; grid-template-columns: minmax(180px, 296px) minmax(0, 1.3fr) minmax(0, 1fr); gap: 36px; align-items: center }
  .say { display: flex; flex-direction: column; gap: 14px; min-width: 0 }
  .t { font-size: clamp(30px, 4.2vw, 60px); display: -webkit-box; -webkit-line-clamp: 3; line-clamp: 3; -webkit-box-orient: vertical; overflow: hidden }
  .wide { grid-template-columns: minmax(0, 1.75fr) minmax(0, 1fr); gap: 44px 48px }
  .wide > :only-child { grid-column: 1 / -1 }
  .duo { display: grid; grid-template-columns: repeat(auto-fit, minmax(min(300px, 100%), 1fr)); gap: 2px 16px }
  .faces { display: grid; grid-template-columns: repeat(auto-fit, minmax(110px, 1fr)); gap: 22px 12px }
  @media (max-width: 1180px) { .hero { grid-template-columns: minmax(160px, 260px) minmax(0, 1fr) } .next { display: none } }
  @media (max-width: 760px) { .acc { display: inline-flex } .hero { display: grid; grid-template-columns: minmax(0, 1fr); gap: 18px } .hero > a { max-width: 240px } }
</style>
