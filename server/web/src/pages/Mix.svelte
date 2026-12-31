<script lang="ts">
  import { long, many, post, tz, type Auto } from '../api'
  import { me, player, router, trying } from '../state.svelte'
  import Art from '../parts/Art.svelte'
  import Glow from '../parts/Glow.svelte'
  import Icon from '../parts/Icon.svelte'
  import Load from '../parts/Load.svelte'
  import Songs from '../parts/Songs.svelte'
  let { key }: { key: string } = $props()
  // “38 songs, 2 h 45 min · chosen from 180 in your library”
  const about = (a: Auto, n: number) => { const m = /^([\d,]+) songs? in your library$/.exec(a.sub); return !m ? (a.sub ? ' · ' + a.sub : '') : +m[1].replace(',', '') > n ? ` · chosen from ${m[1]} in your library` : '' }
  const keep = (a: Auto) => trying(async () => { const name = a.title + ', ' + new Date().toLocaleDateString('en-GB', { day: 'numeric', month: 'long' }); const r = await post<{ id: string }>('/playlists', { name, songs: a.songs!.map((s) => s.id) }); await me.refresh(); router.go('/playlist/' + r.id) }, 'Kept as a playlist')
</script>

<Load path="/autos/{encodeURIComponent(key)}?tz={tz()}">{#snippet show(a: Auto)}
  {@const l = a.songs ?? []}{@const from = { title: a.title, href: '/mix/' + encodeURIComponent(key), kind: 'playlist' }}
  <Glow id={a.covers[0]} />
  <header class="hero"><div class="pic"><Art keyName={key} covers={a.covers} color={a.color} r={12} /></div><div style="display:flex;flex-direction:column;gap:14px;min-width:0"><p>Made for {me.user?.name}</p><h1 class="big">{a.title}</h1><p style="color:#ddd">{many(l.length, 'song')}, {long(l.reduce((n, s) => n + s.ms, 0))}{about(a, l.length)}</p>
    <div class="row" style="gap:10px"><button type="button" class="p solid" onclick={() => player.start(l, 0, from, false)}><Icon name="play" size={22} />Play</button><button type="button" class="p" onclick={() => player.shuffled(l, from)}><Icon name="shuffle" size={22} />Shuffle</button>{#if !me.guest}<button type="button" class="p" onclick={() => keep(a)}><Icon name="save" size={22} />Keep as a playlist</button>{/if}</div></div></header>
  <Songs songs={l} {from} album why={l.some((s) => s.why)} />
{/snippet}</Load>

<style>
  .hero { display: flex; gap: 40px; align-items: center; padding-top: 32px }
  .pic { width: clamp(160px, 20vw, 240px); flex: none; display: flex }
  h1 { font-size: clamp(34px, 5vw, 72px) }
</style>
