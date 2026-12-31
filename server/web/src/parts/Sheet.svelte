<script lang="ts">
  import type { Snippet } from 'svelte'
  import Icon from './Icon.svelte'
  let { title, sub = '', wide = false, close, children }: { title: string; sub?: string; wide?: boolean; close: () => void; children: Snippet } = $props()
  const id = $props.id()
  const shown = (el: HTMLDialogElement) => { el.showModal() }
</script>

<!-- svelte-ignore a11y_no_noninteractive_element_interactions -->
<dialog use:shown class:wide onclose={close} onkeydown={(e) => { if (e.key !== 'Escape') e.stopPropagation() }} aria-labelledby={id}>
  <div class="top"><div style="flex:1;min-width:0"><h2 {id}>{title}</h2>{#if sub}<p class="soft" style="line-height:24px">{sub}</p>{/if}</div><button type="button" class="i" style="width:44px;height:44px" aria-label="Close" onclick={close}><Icon name="x" /></button></div>
  {@render children()}
</dialog>

<style>
  dialog { border: 1px solid rgba(255,255,255,.12); border-radius: 22px; background: #1d1d1d; color: #fff; padding: 26px; width: min(540px, calc(100vw - 32px)); max-height: calc(100dvh - 32px); overflow: auto; font-family: Roboto, system-ui, sans-serif }
  dialog[open] { display: flex; flex-direction: column; gap: 18px }
  .wide { width: min(700px, calc(100vw - 32px)) }
  dialog::backdrop { background: rgba(0,0,0,.65) }
  .top { display: flex; gap: 12px; align-items: flex-start }
  h2 { overflow-wrap: anywhere }
  @media (max-width: 760px) { dialog { padding: 20px 16px } }
</style>
