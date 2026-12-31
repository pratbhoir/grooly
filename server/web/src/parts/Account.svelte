<script lang="ts">
  // One's own button, at the top right of every page.
  import { me, over, router, signOut, type Choice } from '../state.svelte'
  import Who from './Who.svelte'
  const go = (icon: Choice['icon'], label: string, path: string): Choice => ({ icon, label, run: () => router.go(path) })
  const items = (): Choice[] => [
    ...(me.guest ? [] : [go('graph', 'Your listening', '/stats'), go('clock', 'History', '/library?tab=History')]),
    go('gear', 'Settings', '/settings'),
    ...(me.owner ? [go('server', 'This server', '/server')] : []),
    { icon: 'out', label: 'Sign out', line: true, run: signOut },
  ]
</script>

{#if me.user}{@const u = me.user}<button type="button" aria-label="Account: {u.name}" title={u.name} aria-haspopup="menu" aria-expanded={!!over.menu?.who} onclick={(e) => over.open(e, items(), u)}><Who name={u.name} size={44} /></button>{/if}

<style>
  /* In the middle of the first line of buttons, and flush with the right side of the page. A percentage
     counts from the page without the rail here, so half of the rail is added. */
  button { position: absolute; z-index: 2; top: 26px; right: calc(max(48px, var(--side) + var(--rail) / 2) - 4px); padding: 4px; border: 0; border-radius: 50%; background: none; cursor: pointer; display: flex; box-shadow: inset 0 0 0 2px transparent; transition: box-shadow .15s }
  button:hover, button[aria-expanded=true] { box-shadow: inset 0 0 0 2px #fff }
  /* The search field is higher than a row of buttons. */
  :global(.main:has(> .find)) button { top: 38px }
  @media (max-width: 760px) { button { top: 14px; right: 12px } :global(.main:has(> .find)) button { top: 30px } }
</style>
