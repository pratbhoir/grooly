<script lang="ts">
  import { clock, many, type Song } from '../api'
  import { likes, me, over, player, songMenu, type Choice } from '../state.svelte'
  import Cover from './Cover.svelte'
  import Icon from './Icon.svelte'
  let { song, play, no = 0, art = true, sub, note = '', plays = false, more = [], simple = false, album = false }: { song: Song; play: () => void; no?: number; art?: boolean; sub?: string; note?: string; plays?: boolean; more?: Choice[]; simple?: boolean; album?: boolean } = $props()
  const now = $derived(player.song?.id === song.id)
</script>

<li class="r" class:now style:opacity={song.playable ? 1 : .5}>
  <button type="button" class="t0" disabled={!song.playable} onclick={() => (now ? player.toggle() : play())} aria-label="{now && player.playing ? 'Pause' : 'Play'} {song.title} by {song.artist}">
    {#if no}<span class="no">{#if now}<Icon name="bars" size={20} />{:else}{no}{/if}</span>{/if}
    {#if art}<span class="pic"><Cover id={song.albumId} />{#if now && !no}<span class="mark"><Icon name="bars" size={22} /></span>{/if}</span>{/if}
    <span class="names"><span class="cut t1">{song.title}</span>{#if sub !== ''}<span class="cut small soft">{song.playable ? sub ?? song.artist : 'The file is not here right now'}{#if album && song.playable}<span class="inl">{" · " + song.album}</span>{/if}</span>{/if}</span>
  </button>
  {#if album}<span class="alb"><a class="cut small" href="/album/{song.albumId}">{song.album}</a></span>{/if}
  {#if note}<span class="num hide note cut">{note}</span>{/if}
  {#if plays}<span class="num hide" style="width:86px">{song.plays ? many(song.plays, 'play') : ''}</span>{/if}
  {#if !simple && !me.guest}<button type="button" class="i hide heart" class:faint={!likes.is(song)} aria-label="{likes.is(song) ? 'Remove from favourites' : 'Add to favourites'}: {song.title}" aria-pressed={likes.is(song)} onclick={() => likes.toggle(song)}><Icon name={likes.is(song) ? 'heartf' : 'heart'} size={20} /></button>{/if}
  <span class="num len">{clock(song.ms)}</span>
  {#if !simple}<button type="button" class="i" aria-label="More for {song.title}" aria-haspopup="menu" onclick={(e) => over.open(e, songMenu(song, more))}><Icon name="more" size={20} /></button>{/if}
</li>

<style>
  .now { background: rgba(255,255,255,.12) }
  .names { display: flex; flex-direction: column; min-width: 0; flex: 1 }
  .t1 { font-size: 15px; line-height: 21px; font-weight: 500 }
  .no { width: 28px; text-align: center; font-size: 15px; color: #c4c4c4; flex: none; display: flex; justify-content: center; font-variant-numeric: tabular-nums }
  .now .no { color: #fff }
  .pic { position: relative; display: flex }
  .mark { position: absolute; inset: 0; display: flex; align-items: center; justify-content: center; background: rgba(0,0,0,.55); border-radius: 6px }
  .note { width: 20% }
  .len { min-width: 44px; text-align: right }
  .alb { flex: 0 0 32%; min-width: 0; display: none; padding-right: 16px }
  .alb a { min-width: 0; color: #b3b3b3; text-decoration: none; padding: 12px 0 }
  .alb a:hover { color: #fff; text-decoration: underline }
  @media (min-width: 1181px) { .alb { display: flex } .inl { display: none } }
  .i { width: 44px; height: 44px }
  .faint { opacity: 0 }
  .r:hover .faint, .faint:focus-visible { opacity: 1 }
  @media (hover: none) { .faint { opacity: .55 } }
  /* In a narrow row the name comes first: the heart takes the place of the length, only while the row is pointed at. */
  li { position: relative; container-type: inline-size }
  @container (max-width: 560px) {
    .heart { position: absolute; z-index: 1; right: 64px; top: 50%; margin-top: -22px; opacity: 0 }
    .r:hover .heart, .heart:focus-visible { opacity: 1 }
    .r:hover .heart + .len, .heart:focus-visible + .len { opacity: 0 }
  }
  @media (hover: none) { @container (max-width: 560px) { .heart { display: none } } }
</style>
