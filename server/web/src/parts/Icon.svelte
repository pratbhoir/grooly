<script lang="ts">
  import { icons, type IconName } from '../icons'
  let { name, size = 24 }: { name: IconName; size?: number | string } = $props()
</script>

<svg aria-hidden="true" width={size} height={size} viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" style="flex:none">{@html icons[name]}</svg>
