<script lang="ts">
  // Offered where the words are missing or do not move, if the server may look online.
  import { lyrics } from '../lyrics.svelte'
</script>

{#if lyrics.online}<button type="button" class="p" disabled={lyrics.again === 'asking'} onclick={() => lyrics.check()}>{lyrics.again === 'asking' ? 'Checking…' : 'Check again'}</button><span class="small soft" role="status">{lyrics.again === 'same' ? 'Nothing new yet.' : lyrics.again === 'failed' ? 'Could not check just now.' : ''}</span>{/if}
