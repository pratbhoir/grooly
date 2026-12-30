<script lang="ts" generics="K extends string">
  let { label, tabs, value = $bindable(), pick }: { label: string; tabs: readonly (readonly [K, string])[]; value: K; pick?: (k: K) => void } = $props()
</script>

<div class="tabs" role="group" aria-label={label}>
  {#each tabs as [k, t]}<button type="button" class="f" aria-pressed={value === k} onclick={() => { value = k; pick?.(k) }}>{t}</button>{/each}
</div>
