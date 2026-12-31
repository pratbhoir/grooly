<script lang="ts">
  import { clock } from '../api'
  import { likes, me, player } from '../state.svelte'
  import CastButton from './CastButton.svelte'
  import Cover from './Cover.svelte'
  import Icon from './Icon.svelte'
  import Seek from './Seek.svelte'
  import Sleep from './Sleep.svelte'
  const repeats = { off: 'all', all: 'one', one: 'off' } as const
  const cast = $derived(player.cast)
  const loud = $derived(cast.on ? cast.volume : player.muted ? 0 : player.volume)
</script>

{#if player.song}
  {@const s = player.song}
  <div class="dock"><section aria-label="Player" class="bar">
    <div class="what">
      <a href="/playing" aria-label="Open the player" style="display:flex;border-radius:8px"><Cover id={s.albumId} size={56} r={8} /></a>
      <a href="/playing" class="names"><span class="cut t1">{s.title}</span><span class="cut small soft">{#if cast.on}<b>On {cast.speaker?.name}</b> · {/if}{s.artist}</span></a>
      {#if !me.guest}<button type="button" class="i hide" aria-label={likes.is(s) ? 'Remove from favourites' : 'Add to favourites'} onclick={() => likes.toggle(s)}><Icon name={likes.is(s) ? 'heartf' : 'heart'} /></button>{/if}
    </div>
    <div class="mid">
      <div style="display:flex;align-items:center;gap:8px">
        <span class="hide"><button type="button" class="i" class:on={player.shuffle} aria-label="Shuffle" aria-pressed={player.shuffle} onclick={() => player.setShuffle(!player.shuffle)}><Icon name="shuffle" size={20} /></button></span>
        <span class="hide"><button type="button" class="i" aria-label="Previous song" onclick={() => player.prev()}><Icon name="prev" /></button></span>
        {#if cast.on}<span class="phone"><CastButton /></span>{/if}
        <button type="button" class="i solid pp" class:waiting={player.waiting && player.playing} aria-label={player.playing ? 'Pause' : 'Play'} onclick={() => player.toggle()}><Icon name={player.playing ? 'pause' : 'play'} /></button>
        <button type="button" class="i" aria-label="Next song" disabled={player.ended} onclick={() => player.next()}><Icon name="next" /></button>
        <span class="hide"><button type="button" class="i" class:on={player.repeat !== 'off'} aria-label="Repeat: {player.repeat === 'one' ? 'this song' : player.repeat}" onclick={() => { player.repeat = repeats[player.repeat]; player.save() }}><Icon name={player.repeat === 'one' ? 'repeat1' : 'repeat'} size={20} /></button></span>
      </div>
      <div class="time"><span>{clock(player.time)}</span><Seek /><span>{clock(player.length)}</span></div>
    </div>
    <div class="right">
      <CastButton />
      <a class="i" href="/playing?lyrics" aria-label="Lyrics"><Icon name="lyrics" size={22} /></a>
      <a class="i" href="/playing?next" aria-label="Up next"><Icon name="queue" size={22} /></a>
      <Sleep />
      <button type="button" class="i" aria-label={loud ? 'Mute' : 'Sound on'} disabled={cast.on && cast.fixed} onclick={() => (cast.on ? cast.mute() : player.mute())}><Icon name={loud ? 'vol' : 'vol0'} size={22} /></button>
      <div style="width:96px;display:flex"><input type="range" aria-label={cast.on ? `Volume of ${cast.speaker?.name}` : 'Volume'} title={cast.on && cast.fixed ? 'Change the volume on the device itself' : undefined} disabled={cast.on && cast.fixed} min="0" max="1" step="0.02" value={loud} style="--at:{loud * 100}%" oninput={(e) => (cast.on ? cast.setVolume(+e.currentTarget.value) : player.setVolume(+e.currentTarget.value))}></div>
    </div>
  </section></div>
{/if}

<style>
  .what { display: flex; align-items: center; gap: 14px; min-width: 0 }
  .names { display: flex; flex-direction: column; justify-content: center; min-height: 48px; min-width: 0; text-decoration: none }
  .t1 { font-size: 15px; line-height: 21px; font-weight: 500 }
  .i { width: 44px; height: 44px }
  .pp { width: 46px; height: 46px }
  .waiting { animation: wait 1s infinite alternate }
  @keyframes wait { to { opacity: .55 } }
  .names b { color: #fff; font-weight: 500 }
  .phone { display: none }
  @media (max-width: 760px) { .phone { display: inline-flex } }
</style>
