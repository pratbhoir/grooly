<script lang="ts">
  import { tz, type Auto } from '../api'
  import Art from '../parts/Art.svelte'
  import Card from '../parts/Card.svelte'
  import Glow from '../parts/Glow.svelte'
  import Head from '../parts/Head.svelte'
  import Load from '../parts/Load.svelte'
  import { get } from '../api'
  import { me } from '../state.svelte'
  let keeps = $state(false)
  if (!me.guest) get<{ history: boolean }>('/me').then((v) => (keeps = v.history), () => {})
  const groups = [['Mixed for you', /^mix/], ['From your listening', /^(top|repeat|new|back|best|liked)/], ['Languages', /^lang/], ['Genres', /^genre/], ['Decades', /^decade/]] as const
</script>

<Load path="/autos?tz={tz()}">{#snippet show(l: Auto[])}
  <Glow id={l[0]?.covers[0]} />
  <header class="roomy"><h1>Made for you</h1><p style="color:#d0d0d0;margin-top:4px">Playlists that make themselves from your own library.</p></header>
  {#if keeps && !l.some((a) => a.key.startsWith('mix'))}<p class="panel" style="line-height:24px">Your first mix can start the day after about 30 plays from 5 artists, and more follow as you listen. Until then, there is more below.</p>{/if}
  {#each groups as [t, rx]}{@const mine = l.filter((a) => rx.test(a.key))}
    {#if mine.length}<section class="sec"><Head title={t} more={t.startsWith('From') ? 'Your listening' : ''} href="/stats" /><div class="g m5">{#each mine as a (a.key)}<Card href="/mix/{encodeURIComponent(a.key)}" title={a.title} sub={a.sub} wrap>{#snippet art()}<Art keyName={a.key} covers={a.covers} color={a.color} />{/snippet}</Card>{/each}</div></section>{/if}
  {/each}
  {#if !l.length}<p class="empty">Play some music first. Lists appear when there is enough to choose from.</p>{/if}
{/snippet}</Load>
