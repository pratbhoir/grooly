<script lang="ts">
  // Where a match stands: an icon and a word, so colour is not the only sign.
  import Icon from './Icon.svelte'
  let { state }: { state: string } = $props()
  const t = $derived(state === 'sure' ? ['check', 'Sure', 'good'] : state === 'unlikely' ? ['alert', 'Unlikely', 'bad'] : state === 'none' ? ['search', 'Not found', 'plain'] : ['alert', 'Check', 'ask'])
</script>

<span class="tag {t[2]}"><Icon name={t[0] as 'check' | 'search' | 'alert'} size={16} />{t[1]}</span>

<style>
  .tag { display: inline-flex; align-items: center; gap: 6px; font-size: 14px; font-weight: 500; line-height: 20px; white-space: nowrap }
  .ask { color: #ffca6b }
  .bad { color: #ffb4a9 }
  .good { color: #8fe3a5 }
  .plain { color: #c4c4c4 }
</style>
