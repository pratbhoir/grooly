<script lang="ts" generics="T">
  // Fetches a page's data, keeps the old picture while refreshing, and says what went wrong.
  import type { Snippet } from 'svelte'
  import { get } from '../api'
  import { over, router } from '../state.svelte'
  import Icon from './Icon.svelte'
  let { path, show, again = 0 }: { path: string; show: Snippet<[T]>; again?: number } = $props()
  let v = $state.raw<T | null>(null), error = $state(''), at = ''
  async function load(p: string) {
    if (at !== p) v = null
    at = p
    try { const x = await get<T>(p); if (at === p) { v = x; error = '' } } catch (e) { if (at === p) error = (e as Error).message }
  }
  $effect(() => { again; over.edited; load(path) })
</script>

{#if v}{@render show(v)}
{:else if error}<div class="empty"><p role="alert">{error}</p><div class="row"><button type="button" class="p" onclick={() => load(path)}>Try again</button><button type="button" class="p" onclick={() => router.back()}><Icon name="back" size={22} />Go back</button></div></div>{/if}
