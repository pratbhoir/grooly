<script lang="ts">
  import { day, long, many, tz } from '../api'
  import Cover from '../parts/Cover.svelte'
  import Face from '../parts/Face.svelte'
  import Glow from '../parts/Glow.svelte'
  import Icon from '../parts/Icon.svelte'
  import Load from '../parts/Load.svelte'
  import Tabs from '../parts/Tabs.svelte'
  type Top = { id: string; name: string; sub: string; cover: string; picture?: number; plays: number; ms: number; was: number }
  type V = { ms: number; before: number; compare: boolean; plays: number; songs: number; new: number; unit: 'day' | 'month' | 'year'; buckets: { at: number; ms: number }[]; topSongs: Top[]; topArtists: Top[]; topAlbums: Top[] }
  type P = 'week' | 'month' | 'year' | 'all'
  let period = $state<P>('week'), what = $state<'topArtists' | 'topAlbums' | 'topSongs'>('topArtists')
  const before = { week: 'the week before', month: 'the 30 days before', year: 'the year before', all: '' }
  const name = (at: number, u: V['unit'], n: number) => u === 'year' ? String(new Date(at).getFullYear()) : u === 'month' ? day(at, { month: 'short' }) : n > 7 ? day(at, { day: 'numeric' }) : day(at, { weekday: 'short' })
  const whole = (at: number, u: V['unit']) => u === 'year' ? String(new Date(at).getFullYear()) : u === 'month' ? day(at, { month: 'long', year: 'numeric' }) : day(at, { weekday: 'long', day: 'numeric', month: 'long' })
  const span = (v: V) => { const f = v.buckets[0].at; return period === 'all' ? `Since ${day(f, { month: 'long', year: 'numeric' })}` : period === 'year' ? `${day(f, { month: 'long', year: 'numeric' })} to now` : `${day(f, { day: 'numeric', month: 'long' })} to today` }
  const href = { topArtists: '/artist/', topAlbums: '/album/', topSongs: '/album/' }
</script>

<Load path="/stats?period={period}&tz={tz()}">{#snippet show(v: V)}<Glow id={v.topSongs[0]?.cover} />{/snippet}</Load>
<header class="head" style="flex-wrap:wrap"><div><h1>Your listening</h1><p style="color:#d0d0d0">Only you can see this page.</p></div><Tabs label="Period" tabs={[['week', 'Week'], ['month', 'Month'], ['year', 'Year'], ['all', 'All time']]} bind:value={period} /></header>
<Load path="/stats?period={period}&tz={tz()}">{#snippet show(v: V)}
  {@const top = Math.max(...v.buckets.map((b) => b.ms), 1)}{@const best = v.buckets.findIndex((b) => b.ms === top)}{@const song = v.topSongs[0]}{@const list = v[what]}
  <section><p style="color:#ddd">{span(v)}</p><p class="big" style="font-size:clamp(44px,6vw,76px)">{long(v.ms)}</p>
    <p style="color:#ddd;margin-top:6px">{!v.compare || period === 'all' ? many(v.plays, 'play') : v.ms === v.before ? 'The same as ' + before[period] : `${long(Math.abs(v.ms - v.before))} ${v.ms > v.before ? 'more' : 'less'} than ${before[period]}`}</p></section>
  {#if !v.plays}<div class="empty"><h2>Nothing played in this time</h2><p>A song counts after half of it, or 4 minutes.</p></div>{:else}
    <section class="two mid2">
      <div class="chart" role="img" aria-label="Listening time: {v.buckets.filter((b) => b.ms).map((b) => `${whole(b.at, v.unit)} ${long(b.ms)}`).join(', ')}">
        {#each v.buckets as b, i}<div class="col" class:max={i === best} title="{whole(b.at, v.unit)}: {long(b.ms)}"><b>{long(b.ms)}</b><i style="height:{b.ms ? Math.max(1.5, (74 * b.ms) / top) : 0}%"></i><span class:few={v.buckets.length > 12 && i % 5 !== 4}>{name(b.at, v.unit, v.buckets.length)}</span></div>{/each}
      </div>
      <div style="display:flex;flex-direction:column;gap:28px;min-width:0">{#if song}<a class="song" href="/album/{song.cover}"><Cover id={song.cover} size={132} r={10} lazy={false} /><span style="min-width:0"><span style="color:#ddd">Your song</span><b class="title">{song.name}</b><span style="color:#ddd">{song.sub} · {many(song.plays, 'play')}</span></span></a>{/if}
        <dl>{#each [[v.plays, v.plays === 1 ? 'play' : 'plays'], [v.songs, v.songs === 1 ? 'song' : 'different songs'], [v.new, v.new === 1 ? 'first listen' : 'first listens']] as [n, t]}<div><dt>{t}</dt><dd>{n.toLocaleString('en')}</dd></div>{/each}</dl></div>
    </section>
    <section class="sec"><Tabs label="Most played" tabs={[['topArtists', 'Artists'], ['topAlbums', 'Albums'], ['topSongs', 'Songs']]} bind:value={what} />
      <ol class="list">{#each list as t, i (t.id)}{@const up = t.was ? t.was - (i + 1) : 0}
        <li><a class="r top" href={href[what] + (what === 'topSongs' ? t.cover : t.id)}><span class="no">{i + 1}</span>
          <span class="mv">{#if v.compare && t.was}<Icon name={up > 0 ? 'up' : up < 0 ? 'dn' : 'same'} size={18} /><span class="hid">{up > 0 ? `up ${up}` : up < 0 ? `down ${-up}` : 'no change'}</span>{/if}</span>
          {#if what === 'topArtists'}<Face of={t} size={56} />{:else}<Cover id={t.cover} size={56} />{/if}<span style="flex:1;min-width:0"><span class="cut" style="display:block;font-size:17px;line-height:24px;font-weight:500">{t.name}</span><span class="cut small soft" style="display:block">{t.sub ? t.sub + ' · ' : ''}{many(t.plays, 'play')}</span></span>
          <span class="track hide"><span style="width:{(100 * t.ms) / Math.max(...list.map((x) => x.ms), 1)}%"></span></span><span class="num" style="width:78px;text-align:right">{long(t.ms)}</span></a></li>{/each}</ol></section>
  {/if}
{/snippet}</Load>

<style>
  .mid2 { grid-template-columns: minmax(0, 1.35fr) minmax(0, 1fr) }
  .chart { display: flex; height: 230px; gap: 4px; align-items: flex-end }
  .col span { font-size: 13px; line-height: 18px; color: #d0d0d0; white-space: nowrap }
  .col b { position: relative }
  .song { display: flex; gap: 22px; align-items: center; text-decoration: none }
  .title { display: block; font-size: 28px; line-height: 34px; font-weight: 900; overflow-wrap: anywhere }
  dl { margin: 0; display: grid; grid-template-columns: repeat(3, minmax(0, 1fr)); gap: 12px }
  dl div { display: flex; flex-direction: column-reverse }
  dd { margin: 0; font-size: 28px; line-height: 34px; font-weight: 900 }
  dt { font-size: 14px; color: #c4c4c4 }
  .no { width: 26px; text-align: center; font-size: 19px; font-weight: 700; flex: none }
  .mv { width: 22px; display: flex; color: #c4c4c4; flex: none }
  .top { min-height: 74px }
  .track { flex: 1.1; height: 6px; border-radius: 3px; background: rgba(255,255,255,.12); overflow: hidden }
  .track span { display: block; height: 100%; border-radius: 3px; background: #c8c8c8 }
  @media (max-width: 1180px) { .mid2 { grid-template-columns: minmax(0, 1fr) } }
  @media (max-width: 760px) { .few { visibility: hidden } .chart { gap: 1px } }
</style>
