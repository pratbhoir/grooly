<script lang="ts" generics="K extends string">
  // One of a few, side by side.
  let { label, items, value, pick }: { label: string; items: readonly (readonly [K, string])[]; value: K; pick: (k: K) => void } = $props()
</script>

<div class="seg" role="group" aria-label={label}>{#each items as [k, t]}<button type="button" aria-pressed={k === value} onclick={() => pick(k)}>{t}</button>{/each}</div>

<style>
  .seg { display: flex; gap: 4px; background: rgba(255,255,255,.12); border-radius: 14px; padding: 4px }
  button { flex: 1; min-height: 44px; border: 0; border-radius: 10px; padding: 0 14px; font: 500 14px Roboto, system-ui, sans-serif; white-space: nowrap; cursor: pointer; background: none; color: #fff }
  button:hover { background: rgba(255,255,255,.1) }
  button[aria-pressed=true] { background: #fff; color: #0f0f0f }
  @media (max-width: 760px) { button { padding: 0 8px } }
</style>
