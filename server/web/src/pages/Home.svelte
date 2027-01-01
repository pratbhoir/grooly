<script lang="ts">
  import { clock, day, dayName, get, many, tz, type Album, type Artist, type Auto, type Song } from '../api'
  import { order, rowOf, rowTitle, stageNow, tipsOf, unseen, type HomeInfo, type Recent } from '../home'
  import { asks, gather, likes, me, over, player, router, trying, type From, type Kind } from '../state.svelte'
  import Art from '../parts/Art.svelte'
  import Card from '../parts/Card.svelte'
  import Cover from '../parts/Cover.svelte'
  import Face from '../parts/Face.svelte'
  import Glow from '../parts/Glow.svelte'
  import Growing from '../parts/Growing.svelte'
  import Head from '../parts/Head.svelte'
  import Icon from '../parts/Icon.svelte'
  import Mosaic from '../parts/Mosaic.svelte'
  import Notice from '../parts/Notice.svelte'
  import PickArtists from '../parts/PickArtists.svelte'
  import Seek from '../parts/Seek.svelte'
  import SongRow from '../parts/SongRow.svelte'
  import StartCards from '../parts/StartCards.svelte'
  import Tile from '../parts/Tile.svelte'

  let h = $state.raw<HomeInfo | null>(null), autos = $state.raw<Auto[]>([]), artists = $state.raw<Artist[]>([]), fresh = $state.raw<Album[]>([]), often = $state.raw<Song[]>([])
  let error = $state(''), picking = $state(false)
  const hour = new Date().getHours()
  const hello = hour < 5 ? 'Good night' : hour < 12 ? 'Good morning' : hour < 18 ? 'Good afternoon' : 'Good evening'
  const info = () => get<HomeInfo>('/home?tz=' + tz()), made = () => get<Auto[]>('/autos?tz=' + tz())
  async function load() {
    try {
      const [i, a, n, ar, of] = await Promise.all([info(), made(), get<Album[]>('/albums?by=new&limit=24'), get<Artist[]>('/artists?by=yours&limit=8'), me.guest ? [] : get<Song[]>('/songs?by=plays&limit=10')])
      h = i; autos = a; artists = ar; often = of
      fresh = unseen(n, i.recent, player.song ?? i.last?.song, i.stage === 'regular' ? 7 : 14)
      error = ''
    } catch (e) { error = (e as Error).message }
  }
  $effect(() => { over.edited; load() })
  // The song before has just been reported: what was played last, and how far the mixes are, may be different now.
  let before = player.song?.id
  $effect(() => {
    const id = player.song?.id
    if (id === before) return
    before = id
    const t = setTimeout(async () => {
      const i = await info().catch(() => h)
      // The first mix takes the place of the card at once, so both change together.
      if (i?.stage === 'regular' && h?.stage !== 'regular') autos = await made().catch(() => autos)
      h = i
    }, 1200)
    return () => clearTimeout(t)
  })

  const playAlbum = (a: { id: string; name: string }) => trying(async () => player.start(await gather('album', a.id), 0, { title: a.name, href: '/album/' + a.id, kind: 'album' }))
  const playAuto = (a: { key: string; title: string }) => trying(async () => { const r = await get<Auto>(`/autos/${encodeURIComponent(a.key)}?tz=${tz()}`); player.start(r.songs!, 0, { title: a.title, href: '/mix/' + encodeURIComponent(a.key), kind: 'playlist' }) })
  const FAVOURITES: From = { title: 'Favourites', href: '/library?tab=Songs&by=liked', kind: 'list' }, ALL: From = { title: 'All songs', href: '/library?tab=Songs', kind: 'list' }
  const mixed = (liked: boolean) => trying(async () => player.shuffled(await get<Song[]>(`/songs?by=${liked ? 'likedrandom' : 'random'}&limit=500`), liked ? FAVOURITES : ALL))
  const hrefOf = (r: Recent) => (r.kind === 'liked' ? FAVOURITES.href : r.kind === 'song' ? '/album/' + r.song!.albumId : `/${r.kind}/${encodeURIComponent(r.id)}`)
  function again(r: Recent) {
    if (r.kind === 'song') return player.start([r.song!], 0, null, false)
    if (r.kind === 'mix') return playAuto({ key: r.id, title: r.title })
    if (r.kind === 'album') return playAlbum({ id: r.id, name: r.title })
    return trying(async () => player.start(r.kind === 'liked' ? await get<Song[]>('/songs?by=liked&limit=500') : await gather(r.kind as Kind, r.id), 0, r.kind === 'liked' ? FAVOURITES : { title: r.title, href: hrefOf(r), kind: r.kind }))
  }

  const stage = $derived(stageNow(h?.stage ?? 'empty', !!player.song))
  const last = $derived(!player.song && ['start', 'regular', 'away'].includes(stage) ? h?.last : undefined)
  const s = $derived(player.song ?? last?.song)
  const lists = $derived(rowOf(autos, stage))
  const tips = $derived(h ? tipsOf(h, stage, !s) : [])
  // Somebody who has just started has no list of songs worth showing yet.
  const most = $derived(stage === 'regular' || stage === 'away' || (stage === 'start' && often.length === 10) ? often : [])
  const when = (at: number) => { const d = dayName(at); return d === 'Today' || d === 'Yesterday' ? d.toLowerCase() : 'on ' + day(at, { day: 'numeric', month: 'long', ...(new Date(at).getFullYear() === new Date().getFullYear() ? {} : { year: 'numeric' }) }) }
  const heights = [46, 78, 92, 64, 38]
</script>

<Glow id={s?.albumId ?? fresh[0]?.id} />
<header class="head">
  <h1 tabindex="-1">{hello}{me.user ? ', ' + me.user.name : ''}</h1>
  <a class="look hide" href="/search"><Icon name="search" size={22} />Search your music</a>
</header>

{#if me.owner}<Notice read={load} />{/if}

{#if asks.waiting}<a class="panel row tell" href="/requests"><Icon name="into" /><span style="flex:1">{many(asks.waiting, 'request')} for music {asks.waiting === 1 ? 'is' : 'are'} waiting for you</span><Icon name="fwd" size={20} /></a>{/if}
{#if error}<div class="empty"><p role="alert">{error}</p><button type="button" class="p" onclick={load}>Try again</button></div>{/if}

{#if h?.stage === 'empty'}
  <div class="empty"><Icon name="folder" size={48} />{#if h.scanning}<h2>Your music is being read</h2><p>It appears here as soon as that is done.</p>{#if !me.owner}<button type="button" class="p" onclick={load}>Look again</button>{/if}
    {:else}<h2>No music yet</h2>{#if me.owner}<p>Tell Grooly where your music is. It only reads your files, and changes one only when you ask for that.</p><button type="button" class="p solid" onclick={() => router.go('/server?tab=Folders')}>Add a music folder</button>{:else}<p>The owner has not added music yet.</p>{/if}{/if}</div>
{/if}

{#snippet top()}
  {#if s}
    <section class="hero" aria-label={player.song && player.playing ? 'Playing now' : 'Continue'}>
      <a class="cover" href={player.song ? '/playing' : '/album/' + s.albumId} aria-label={player.song ? 'Open the player' : 'Open the album'}><Cover id={s.albumId} size="100%" r={10} lazy={false} shadow /></a>
      <div class="say">
        <p class="soft">{last ? 'Last played ' + when(last.at) : player.playing ? 'Playing now' : 'Continue where you stopped'}</p>
        <h2 class="big t">{s.title}</h2>
        <p class="by">{s.artist} · {s.album}</p>
        {#if player.song}<div class="time" style="max-width:420px"><span>{clock(player.time)}</span><Seek /><span>{clock(player.length)}</span></div>{/if}
        <div class="row acts"><button type="button" class="p solid" onclick={() => (last ? player.start([last.song], 0, null, false) : player.toggle())}><Icon name={player.playing ? 'pause' : 'play'} size={22} />{last ? 'Play again' : player.playing ? 'Pause' : 'Continue'}</button>{#if player.song}<a class="p" href="/playing?lyrics"><Icon name="lyrics" size={22} />Lyrics</a>{/if}
          {#if !me.guest}<button type="button" class="i" style="width:48px;height:48px" aria-label={likes.is(s) ? 'Remove from favourites' : 'Add to favourites'} onclick={() => likes.toggle(s)}><Icon name={likes.is(s) ? 'heartf' : 'heart'} /></button>{/if}</div>
      </div>
      {#if player.queue.length > player.index + 1}
        <div class="next"><p class="soft">Up next</p><ol class="list">{#each player.queue.slice(player.index + 1, player.index + 5) as q, i}<SongRow song={q} simple play={() => player.jump(player.index + 1 + i)} />{/each}</ol></div>
      {:else}
        <div class="quick">
          {#if h!.favourites}<button type="button" onclick={() => mixed(true)}><span class="sq" style="background:#8f1d3f"><Icon name="heart" size={28} /></span><span class="what"><b>Favourites</b><span class="soft small">{many(h!.favourites, 'song')}{h!.favourites > 1 ? ', mixed' : ''}</span></span><span class="end"><Icon name="play" /></span></button>{/if}
          <button type="button" onclick={() => mixed(false)}><span class="sq" style="background:#33297d"><Icon name="shuffle" size={28} /></span><span class="what"><b>Shuffle all</b><span class="soft small">From {many(h!.songs, 'song')}</span></span><span class="end"><Icon name="play" /></span></button>
        </div>
      {/if}
    </section>
  {:else}
    <section class="welcome" aria-label="Welcome">
      <div><h2>{many(h!.songs, 'song')}, ready to play</h2><p>{stage === 'guest' ? 'Pick something below, or let Grooly choose.' : stage === 'off' ? 'You asked Grooly not to keep what you play, so this page stays the same. You can change that in Settings.' : 'Play some music, and this page starts to follow your taste.'}</p>
        <div class="row acts"><button type="button" class="p solid" onclick={() => mixed(false)}><Icon name="shuffle" size={22} />Shuffle all</button>{#if !me.guest}<button type="button" class="p" onclick={() => (picking = true)}><Icon name="heart" size={22} />{h!.artists ? `Change artists (${h!.artists})` : 'Choose artists you like'}</button>{/if}</div></div>
      <div class="wall" aria-hidden="true">{#each heights as y, i}<span style="height:{y}%">{#if fresh.length}<Cover id={fresh[i % fresh.length].id} size="100%" r={0} />{/if}</span>{/each}</div>
    </section>
  {/if}
{/snippet}

{#snippet picture(r: Recent)}{#if r.kind === 'mix'}<Art keyName={r.id} covers={r.covers} color={r.color} />{:else if r.artist}<Face of={r.artist} size="100%" />{:else if r.kind === 'playlist' || r.kind === 'liked'}<Mosaic covers={r.covers} size="100%" />{:else}<Cover id={r.covers[0]} size="100%" r={8} />{/if}{/snippet}

{#if h && h.stage !== 'empty'}{#each order(stage) as part (part)}
  {#if part === 'top'}{@render top()}
  {:else if part === 'grow'}{#if h.growing}<Growing {h} />{/if}
  {:else if part === 'recent'}{#if h.recent.length}
    <section class="sec"><Head title="Recently played" more="History" href="/library?tab=History" />
      {#if h.recent.length < 5}<div class="tiles">{#each h.recent as r (r.kind + r.id)}<Tile href={hrefOf(r)} title={r.title} sub={r.sub} play={() => again(r)}>{#snippet art()}{@render picture(r)}{/snippet}</Tile>{/each}</div>
      {:else}<div class="g a7 one s">{#each h.recent as r (r.kind + r.id)}<Card href={hrefOf(r)} title={r.title} sub={r.sub} play={() => again(r)}>{#snippet art()}{@render picture(r)}{/snippet}</Card>{/each}</div>{/if}</section>{/if}
  {:else if part === 'lists'}{#if lists.length}
    <section class="sec"><Head title={rowTitle(lists, stage)} more="See all" href="/foryou" /><div class="g a7 one s">{#each lists as a (a.key)}<Card href="/mix/{encodeURIComponent(a.key)}" title={a.title} sub={a.sub} wrap touch play={() => playAuto(a)}>{#snippet art()}<Art keyName={a.key} covers={a.covers} color={a.color} />{/snippet}</Card>{/each}</div></section>{/if}
  {:else if part === 'two'}{#if most.length || artists.length}
    <div class="two wide">
      {#if most.length}<section class="sec"><Head title="You play these most" more="Your listening" href="/stats" /><ol class="list duo">{#each most as x, i (x.id)}<SongRow song={x} play={() => player.start(most, i, { title: 'You play these most', href: '/', kind: 'list' })} />{/each}</ol></section>{/if}
      {#if artists.length}<section class="sec"><Head title={h.by >= 8 ? 'Artists you play' : 'Artists'} more="See all" href="/library?tab=Artists" /><div class="faces" class:alone={!most.length}>{#each artists as a (a.id)}<a class="c" href="/artist/{a.id}" style="align-items:center;gap:12px"><span class="face"><Face of={a} size="100%" /></span><span class="cut" style="max-width:100%;font-size:15px;font-weight:500">{a.name}</span></a>{/each}</div></section>{/if}
    </div>{/if}
  {:else if part === 'tips'}{#if tips.length}<StartCards {h} {tips} choose={() => (picking = true)} closed={(l) => (h = { ...h!, closed: l })} />{/if}
  {:else if part === 'fresh'}{#if fresh.length}
    <section class="sec"><Head title="New in your library" more="See all" href="/library?tab=Albums&by=new" /><div class="g a7 s" class:one={fresh.length < 8}>{#each fresh as a (a.id)}<Card href="/album/{a.id}" title={a.name} sub={a.artist} play={() => playAlbum(a)}>{#snippet art()}<Cover id={a.id} size="100%" r={8} />{/snippet}</Card>{/each}</div></section>{/if}{/if}
{/each}{/if}
{#if picking}<PickArtists close={() => (picking = false)} saved={load} />{/if}

<style>
  .look { display: flex; align-items: center; gap: 12px; width: 340px; height: 48px; padding: 0 20px; border-radius: 24px; background: rgba(255,255,255,.14); text-decoration: none; font-size: 15px; color: #e6e6e6 }
  .tell { text-decoration: none; background: rgba(255,255,255,.12); font-weight: 500; flex-wrap: nowrap }
  .hero { display: grid; grid-template-columns: minmax(180px, 296px) minmax(0, 1.3fr) minmax(0, 1fr); gap: 36px; align-items: center }
  .cover { display: flex; border-radius: 10px }
  h1:focus { outline: 0 }
  .by { font-size: 17px; line-height: 24px; color: #e2e2e2 }
  .acts { gap: 10px }
  .next > .soft { font-size: 15px; font-weight: 500; margin-bottom: 6px }
  .quick { display: grid; gap: 12px }
  .quick button { display: flex; align-items: center; gap: 16px; min-width: 0; border: 0; padding: 12px 18px 12px 12px; border-radius: 16px; background: rgba(255,255,255,.12); color: #fff; font: 400 16px/24px Roboto, system-ui, sans-serif; text-align: left; cursor: pointer }
  .quick button:hover { background: rgba(255,255,255,.2) }
  .quick b { display: block; font-weight: 500 }
  .quick > :only-child { grid-column: 1 / -1 }
  .quick .small { display: block }
  .what { flex: 1; min-width: 0 }
  .end { display: flex }
  .sq { width: 60px; height: 60px; border-radius: 12px; display: grid; place-items: center; flex: none }
  .welcome { display: grid; grid-template-columns: minmax(0, 1.05fr) minmax(0, 1fr); min-height: 330px; border-radius: 24px; overflow: hidden; background: #201536 }
  .welcome > div:first-child { padding: 36px; display: flex; flex-direction: column; justify-content: center; gap: 16px }
  .welcome h2 { font-size: clamp(32px, 3.4vw, 48px); line-height: 1.08; font-weight: 900; letter-spacing: -.02em; text-wrap: balance }
  .welcome p { max-width: 30em; font-size: 17px; line-height: 25px; color: #e2dbf0 }
  .wall { display: flex; align-items: center; justify-content: center; gap: 4.5%; padding: 0 24px; height: 330px; align-self: center }
  .wall span { width: 13%; border-radius: 99px; overflow: hidden; background: #3b2a60 }
  .wall span > :global(*) { width: 100% !important; height: 100% !important; aspect-ratio: auto !important }
  .tiles { display: grid; grid-template-columns: repeat(auto-fit, minmax(min(280px, 100%), 1fr)); gap: 14px }
  .say { display: flex; flex-direction: column; gap: 14px; min-width: 0 }
  .t { font-size: clamp(30px, 4.2vw, 60px); display: -webkit-box; -webkit-line-clamp: 3; line-clamp: 3; -webkit-box-orient: vertical; overflow: hidden }
  .wide { grid-template-columns: minmax(0, 1.75fr) minmax(0, 1fr); gap: 44px 48px }
  .wide > :only-child { grid-column: 1 / -1 }
  .duo { display: grid; grid-template-columns: repeat(auto-fit, minmax(max(min(320px, 100%), calc(50% - 8px)), 1fr)); gap: 2px 16px }
  /* Ten songs in two columns are as high as eight artists in two rows. */
  .faces { display: grid; grid-template-columns: repeat(4, minmax(0, 1fr)); gap: 22px 12px }
  .face { width: min(104px, 100%) }
  .alone { grid-template-columns: repeat(8, minmax(0, 1fr)); gap: 22px }
  .alone .face { width: min(168px, 100%) }
  @media (max-width: 1400px) { .wide { grid-template-columns: minmax(0, 1fr) } .faces { grid-template-columns: repeat(8, minmax(0, 1fr)) } }
  @media (max-width: 1180px) { .hero { grid-template-columns: minmax(160px, 260px) minmax(0, 1fr) } .hero > :nth-child(3) { grid-column: 1 / -1 } .quick, .next .list { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 4px 16px } .quick { gap: 12px } }
  @media (max-width: 1000px) { .faces { grid-template-columns: repeat(4, minmax(0, 1fr)) } }
  @media (max-width: 760px) { .faces { grid-template-columns: repeat(3, minmax(0, 1fr)) } .faces > :nth-child(n + 7), .duo > :global(:nth-child(n + 9)) { display: none }
    .hero { grid-template-columns: 112px minmax(0, 1fr); gap: 4px 16px !important; align-items: start !important }
    .cover { grid-row: 1 / 4 }
    .say { display: contents }
    .say > p, .say > h2 { grid-column: 2 }
    .say > p { font-size: 14px; line-height: 20px }
    .hero .t { font-size: 24px !important; line-height: 28px !important; -webkit-line-clamp: 2; line-clamp: 2 }
    .hero .time { display: flex !important; grid-column: 1 / -1; max-width: none !important; margin-top: 10px }
    .hero .acts { grid-column: 1 / -1; margin-top: 10px; flex-wrap: nowrap }
    .acts .solid { flex: 1; justify-content: center }
    .hero > :nth-child(3) { margin-top: 12px }
    .next .list { grid-template-columns: minmax(0, 1fr) } .next .list > :global(:nth-child(n + 4)) { display: none }
    .quick { gap: 10px } .quick button { padding: 8px; gap: 10px; border-radius: 14px } .quick .sq { width: 44px; height: 44px; border-radius: 10px } .end { display: none } .quick b { font-size: 15px; line-height: 20px } .quick .small { font-size: 13px; line-height: 17px }
    .welcome { grid-template-columns: minmax(0, 1fr) } .welcome > div:first-child { padding: 8px 16px 20px } .welcome h2 { font-size: 32px } .wall { order: -1; height: 170px; width: 100%; padding: 16px 24px 8px } .welcome .p { flex: 1 1 100%; justify-content: center }
  }
</style>
