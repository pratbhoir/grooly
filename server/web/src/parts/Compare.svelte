<script lang="ts" module>
  export type Row = { key: string; label: string; now: string; to: string; on: boolean; note?: string; src?: string }
</script>

<script lang="ts">
  // What a song says now beside what is suggested; only the ticked rows are taken.
  let { rows, set }: { rows: Row[]; set: (key: string, on: boolean) => void } = $props()
</script>

<div class="table">
  <div class="line head small soft" aria-hidden="true"><span></span><span>Detail</span><span>Now</span><span>Suggested</span></div>
  <ul>
    {#each rows as r (r.key)}
      <li><label class="line">
        <input type="checkbox" checked={r.on} onchange={(e) => set(r.key, e.currentTarget.checked)}>
        <span class="small soft">{r.label}</span>
        <span class="was"><span class="hid">now </span>{r.now || 'empty'}{#if r.note}{' '}<span class="small">({r.note})</span>{/if}</span>
        <span class="new"><span class="hid">suggested </span>{#if r.src}<img alt="" src={r.src} onload={(e) => (e.currentTarget as HTMLElement).classList.add('here')} onerror={(e) => (e.currentTarget as HTMLElement).remove()}>{/if}{r.to}</span>
      </label></li>
    {/each}
  </ul>
</div>

<style>
  ul { list-style: none; margin: 0; padding: 0 }
  li { border-top: 1px solid rgba(255,255,255,.12) }
  .line { display: grid; grid-template-columns: 20px 104px minmax(0, 1fr) minmax(0, 1fr); gap: 4px 14px; align-items: center; min-width: 0 }
  .head { padding-bottom: 6px }
  label { padding: 10px 0; min-height: 44px; cursor: pointer }
  label > span { overflow-wrap: anywhere; min-width: 0 }
  input { width: 20px; height: 20px; accent-color: #fff; margin: 0 }
  .was { color: #b3b3b3 }
  .new { color: #8fe3a5; font-weight: 500; display: flex; align-items: center; gap: 10px }
  input:not(:checked) ~ .new { color: #c4c4c4; font-weight: 400 }
  img { width: 40px; height: 40px; border-radius: 6px; object-fit: cover; flex: none; display: none }
  img:global(.here) { display: block }
  @media (max-width: 760px) {
    .head { display: none }
    .line { grid-template-columns: 20px minmax(0, 1fr) }
    label > span { grid-column: 2 }
    .was { text-decoration: line-through; text-decoration-color: rgba(255,255,255,.35) }
  }
</style>
