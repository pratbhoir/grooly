<script lang="ts">
  import { tint } from '../requests'
  let { name, size = 24 }: { name: string; size?: number } = $props()
</script>

<span aria-hidden="true" style="width:{size}px;height:{size}px;border-radius:50%;display:inline-flex;align-items:center;justify-content:center;font-size:{Math.round(size * .46)}px;font-weight:700;flex:none;background:{tint(name)}">{name[0]?.toUpperCase()}</span>
