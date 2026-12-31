<script lang="ts">
  import Icon from './Icon.svelte'
  let { title, more = '', href = '' }: { title: string; more?: string; href?: string } = $props()
</script>

<div class="head"><h2>{title}</h2>{#if more}<a {href} class="m" aria-label="{more}: {title}">{more}<Icon name="fwd" size={18} /></a>{/if}</div>
