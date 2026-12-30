<script lang="ts">
  // What can be done with the match being looked at. It stays in view, however long the card is.
  import { over, type Choice } from '../state.svelte'
  import Icon from './Icon.svelte'
  let { busy, skip, never, more, apply }: { busy: boolean; skip: () => void; never: () => void; more: Choice[]; apply?: { label: string; off: boolean; run: () => void } } = $props()
  const boxed = !!over.find // a menu cannot open over a dialog, so everything is shown there
  const items = (narrow: boolean): Choice[] => [...(narrow ? [{ icon: 'x', label: 'Never suggest', sub: 'Skip only puts it aside. This also keeps it out of later searches.', run: never } as Choice] : []), ...more]
</script>

<div class="acts" class:boxed>
  <button type="button" class="f skip" disabled={busy} onclick={skip} title="Put it aside. You find it again under Skipped.">Skip</button>
  <button type="button" class="f never" disabled={busy} onclick={never} title="Put it aside and keep it out of later searches.">Never suggest</button>
  {#if boxed}{#each more as m (m.label)}<button type="button" class="f" disabled={busy} onclick={m.run}>{m.label}</button>{/each}
  {:else}<button type="button" class="f dots" disabled={busy} aria-label="More for this match" aria-haspopup="menu" onclick={(e) => over.open(e, items(matchMedia('(max-width: 760px)').matches))}><Icon name="more" size={20} /></button>{/if}
  {#if apply}<button type="button" class="f solid apply" disabled={busy || apply.off} onclick={apply.run}>{apply.label}</button>{/if}
</div>

<style>
  .acts { position: sticky; bottom: 0; z-index: 3; display: flex; flex-wrap: wrap; gap: 10px; align-items: center; margin: 4px -20px -20px; padding: 12px 20px; background: #262626; border-top: 1px solid rgba(255,255,255,.14); border-radius: 0 0 18px 18px }
  :global(.main:has(.dock)) .acts { bottom: 124px }
  :global(.main:has(.acts) .dock::before) { top: 0; background: #000 } /* its fade would darken this bar */
  :global(.each) .acts { position: static !important } /* songs inside an album: only the album's own stays */
  /* What was just done is told above the bar, so its buttons stay free. */
  :global(body:has(.acts) .notes) { bottom: 204px }
  .dots { width: 44px; padding: 0; display: inline-flex; align-items: center; justify-content: center }
  .apply { margin-left: auto }
  .acts.boxed { bottom: -24px; margin: 4px -24px -24px; padding: 12px 24px }
  @media (max-width: 760px) {
    .acts { bottom: 76px; margin: 4px -16px -16px; padding: 12px 16px; flex-wrap: nowrap }
    :global(.main:has(.dock)) .acts { bottom: 178px }
    :global(body:has(.acts) .notes) { bottom: 258px }
    .acts.boxed { flex-wrap: wrap }
    .acts:not(.boxed) .never { display: none }
    .skip { flex: 1 }
    .apply { flex: 2; white-space: nowrap; padding: 0 12px }
  }
</style>
