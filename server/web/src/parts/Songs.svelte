<script lang="ts">
  import type { Song } from '../api'
  import { player, type From } from '../state.svelte'
  import SongRow from './SongRow.svelte'
  let { songs, from, numbers = false, art = true, sub, why = false, plays = false, album = false }: { songs: Song[]; from: From; numbers?: boolean; art?: boolean; sub?: (s: Song) => string; why?: boolean; plays?: boolean; album?: boolean } = $props()
</script>

<ol class="list">
  {#each songs as s, i (s.id + i)}
    <SongRow song={s} {art} {plays} {album} no={numbers ? i + 1 : 0} sub={sub?.(s)} note={why ? s.why : ''} play={() => player.start(songs, i, from)} />
  {/each}
</ol>
