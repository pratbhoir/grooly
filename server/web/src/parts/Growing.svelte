<script lang="ts">
  // How far somebody's own mixes are.
  import type { HomeInfo } from '../home'
  let { h }: { h: HomeInfo } = $props()
  const bars = $derived([['Plays', h.plays, h.needPlays], ['Artists', h.by, h.needArtists]] as const)
</script>

<section class="panel grow"><div><h2>{h.soon ? 'Ready. Your mixes can start tomorrow.' : 'Your own mixes are on the way'}</h2><p class="soft">{h.soon ? 'Grooly makes them overnight from what you play.' : `They can start the day after about ${h.needPlays} plays from ${h.needArtists} artists. Songs you play in the phone app count too.`}</p></div>
  <div class="bars">{#each bars as [name, n, need]}{@const v = Math.min(n, need)}
    <div><p class="row two-ends"><span>{name}</span><span>{v} of {need}</span></p><span class="track" role="progressbar" aria-label={name} aria-valuemin="0" aria-valuemax={need} aria-valuenow={v}><span style="width:{(100 * v) / need}%"></span></span></div>{/each}</div></section>

<style>
  .grow { display: grid; grid-template-columns: minmax(0, 1fr) minmax(0, 1fr); gap: 18px 40px; align-items: center; padding: 22px 24px }
  h2 { font-size: 20px; line-height: 27px; margin-bottom: 4px; text-wrap: balance }
  .soft { line-height: 22px }
  .bars { display: grid; gap: 14px }
  .two-ends { justify-content: space-between; font-size: 15px; font-weight: 500; font-variant-numeric: tabular-nums }
  .track { display: block; height: 6px; margin-top: 6px; border-radius: 3px; background: rgba(255,255,255,.2); overflow: hidden }
  .track span { display: block; height: 100%; border-radius: 3px; background: #fff; transition: width .4s }
  @media (max-width: 820px) { .grow { grid-template-columns: minmax(0, 1fr) } }
  @media (max-width: 760px) { .grow { padding: 18px 16px } }
</style>
