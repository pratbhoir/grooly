<script lang="ts">
  import { many, put, type Album, type Artist, type Song } from '../api'
  import { gather, likes, listMenu, me, notes, over, player, trying, type Choice } from '../state.svelte'
  import Card from '../parts/Card.svelte'
  import Cover from '../parts/Cover.svelte'
  import Face from '../parts/Face.svelte'
  import Glow from '../parts/Glow.svelte'
  import Icon from '../parts/Icon.svelte'
  import Load from '../parts/Load.svelte'
  import Songs from '../parts/Songs.svelte'
  let { id }: { id: string } = $props()
  let all = $state(false)
  type V = Artist & { top: Song[]; albums: Album[]; appears: Album[]; near: Artist[]; photo: string; link: string; own: string }
  const every = async (f: (l: Song[]) => void) => { const l = await trying(() => gather('artist', id)); if (l) f(l) }
  const rename = (v: V) => (over.ask = { title: 'Correct the name', text: v.own ? `The files say “${v.own}”. Leave the field empty to go back to that.` : 'It changes for everyone in Grooly. Your music files stay as they are.', field: 'Name', value: v.name, button: 'Save', run: async (name) => { await put('/artists/' + v.id, { name }); over.joined++; notes.say('Name changed') } })
  const menu = (v: V): Choice[] => listMenu(() => gather('artist', id), me.owner && !/^(various|unknown) artists?$/i.test(v.name) ? [
    { icon: 'image', label: 'Change the picture', line: true, run: () => (over.face = v) },
    { icon: 'edit', label: 'Correct the name', run: () => rename(v) },
    { icon: 'join', label: 'Join with another artist', run: () => (over.join = { kind: 'artist', of: v }) }] : [])
</script>

{#snippet albums(title: string, l: Album[])}{#if l.length}<section class="sec"><h2>{title}</h2><div class="g s">{#each l as a (a.id)}<Card href="/album/{a.id}" title={a.name} sub={[a.year || '', title === 'Also on' ? a.artist : ''].filter(Boolean).join(' · ')}>{#snippet art()}<Cover id={a.id} size="100%" r={8} />{/snippet}</Card>{/each}</div></section>{/if}{/snippet}

<Load path="/artists/{id}" again={over.joined + over.pictured}>{#snippet show(v: V)}
  {@const from = { title: v.name, href: '/artist/' + id, kind: 'artist' }}{@const beside = v.albums.length > 0 && v.albums.length < 5 && v.top.length > 2}
  <Glow id={v.cover} face={v.picture ? v : undefined} />
  <header class="hero"><span class="pic"><Face of={v} size="100%" lazy={false} shadow /></span><div class="say"><p>Artist</p><h1 class="big">{v.name}</h1><p style="color:#ddd">{v.albums.length ? many(v.albums.length, 'album') + ', ' : ''}{many(v.songs, 'song')}</p>
    <div class="row" style="gap:10px"><button type="button" class="p solid" onclick={() => every((l) => player.start(l, 0, from, false))}><Icon name="play" size={22} />Play</button><button type="button" class="p" onclick={() => every((l) => player.shuffled(l, from))}><Icon name="shuffle" size={22} />Shuffle</button>
      {#if !me.guest}<button type="button" class="i b" aria-label={likes.is(v) ? 'Remove from favourites' : 'Add to favourites'} aria-pressed={likes.is(v)} onclick={() => likes.toggle(v, 'artists')}><Icon name={likes.is(v) ? 'heartf' : 'heart'} /></button>{/if}
      <button type="button" class="i b" aria-label="More for {v.name}" aria-haspopup="menu" onclick={(e) => over.open(e, menu(v))}><Icon name="more" /></button></div>
    {#if v.photo}<p class="small credit">{#if v.link}<a href={v.link} target="_blank" rel="noreferrer">{v.photo}</a>{:else}{v.photo}{/if}</p>{/if}</div></header>
  <div class:two={beside}>
    <section class="sec"><div class="head"><h2>{v.top.some((s) => s.plays) ? 'Most played' : 'Songs'}</h2>{#if v.top.length > 6}<button type="button" class="f" onclick={() => (all = !all)}>{all ? 'Show fewer' : `Show ${v.top.length}`}</button>{/if}</div><Songs songs={all ? v.top : v.top.slice(0, 6)} {from} sub={(s) => s.album} plays={!beside} /></section>
    {#if beside}<section class="sec"><h2 class="lift">Albums</h2><div class="few">{#each v.albums as a (a.id)}<Card href="/album/{a.id}" title={a.name} sub={a.year ? String(a.year) : ''}>{#snippet art()}<Cover id={a.id} size="100%" r={8} />{/snippet}</Card>{/each}</div></section>{/if}
  </div>
  {#if !beside}{@render albums('Albums', v.albums)}{/if}
  {#if v.near.length}<section class="sec"><h2>Often played together</h2><div class="near">{#each v.near as a (a.id)}<a class="c" href="/artist/{a.id}"><Face of={a} size="100%" /><span class="cut">{a.name}</span></a>{/each}</div></section>{/if}
  {@render albums('Also on', v.appears)}
{/snippet}</Load>

<style>
  .hero { display: flex; gap: 44px; align-items: center; padding-top: 32px }
  .pic { width: clamp(180px, 21vw, 300px); flex: none }
  .say { display: flex; flex-direction: column; gap: 14px; min-width: 0 }
  h1 { font-size: clamp(34px, 5.4vw, 80px) }
  .b { width: 48px; height: 48px }
  .credit { color: #d0d0d0; overflow-wrap: anywhere }
  .credit a { text-decoration: none; display: inline-block; padding: 4px 0 }
  .credit a:hover { text-decoration: underline }
  .lift { min-height: 44px; display: flex; align-items: center }
  .few { display: grid; grid-template-columns: repeat(auto-fill, minmax(min(190px, 44%), 1fr)); gap: 22px }
  .near { display: grid; grid-template-columns: repeat(8, minmax(0, 1fr)); gap: 32px }
  .near .c { align-items: center; gap: 12px; font-size: 15px; line-height: 20px; font-weight: 500; border-radius: 12px }
  .near .c:hover { opacity: .8 }
  .near span { max-width: 100% }
  @media (max-width: 1180px) { .near { grid-template-columns: repeat(auto-fill, minmax(120px, 1fr)); gap: 22px } }
  @media (max-width: 760px) { .hero { padding-top: 0 } .pic { width: min(240px, 62vw); align-self: center } .near { display: flex; overflow-x: auto; gap: 16px; margin-inline: -16px; padding-inline: 16px; scrollbar-width: none } .near .c { flex: 0 0 112px } }
</style>
