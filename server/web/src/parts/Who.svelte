<script lang="ts">
  import { tint } from '../requests'
  let { name, size = 24 }: { name: string; size?: number } = $props()
</script>

<span aria-hidden="true" style="width:{size}px;height:{size}px;border-radius:50%;display:inline-flex;align-items:center;justify-content:center;font:700 {Math.round(size * .46)}px/1 Roboto,system-ui,sans-serif;flex:none;color:#10131a;background:{tint(name)}">{[...name][0]?.toUpperCase()}</span>
