<script lang="ts">
  // The owner says what happens to songs that are added to a playlist later.
  import { modes, type Mode } from '../requests'
  let { value, set, busy = false }: { value: Mode | null; set: (m: Mode) => void; busy?: boolean } = $props()
</script>

<div class="how" role="group" aria-label="Songs added later">{#each modes as [k, title, text] (k)}<button type="button" disabled={busy} aria-pressed={value === k} onclick={() => set(k)}><span class="dot" aria-hidden="true"></span><span><b>{title}</b><span class="small soft">{text}</span></span></button>{/each}</div>

<style>
  .how { display: grid; grid-template-columns: repeat(auto-fit, minmax(min(100%, 178px), 1fr)); gap: 8px }
  button { display: flex; gap: 14px; align-items: flex-start; text-align: start; border: 1px solid rgba(255,255,255,.14); border-radius: 14px; background: none; color: #fff; font: inherit; padding: 12px 14px; cursor: pointer }
  button:hover { background: rgba(255,255,255,.06) }
  button:disabled { opacity: .6; cursor: default }
  button[aria-pressed=true] { border-color: #fff; background: rgba(255,255,255,.08) }
  b, .small { display: block }
  b { font-size: 15px; line-height: 21px; font-weight: 500 }
  .dot { width: 18px; height: 18px; border-radius: 50%; border: 2px solid #9a9a9a; flex: none; margin-top: 2px; box-sizing: border-box }
  button[aria-pressed=true] .dot { border: 5px solid #fff }
</style>
