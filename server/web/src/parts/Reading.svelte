<script lang="ts">
  // What is happening while music is being read: how far, and which stage it is at.
  import Icon from './Icon.svelte'
  let { done, all, online, tidy, link = false }: { done: number; all: number; online: boolean; tidy: boolean; link?: boolean } = $props()

  // How long is left, from how fast it has gone since it was first seen here.
  let from: { at: number; done: number } | null = null, left = $state('')
  $effect(() => {
    if (!all || done >= all) { from = null; left = ''; return }
    from ??= { at: Date.now(), done }
    const did = done - from.done
    if (did < 20) return
    const minutes = Math.ceil(((all - done) * (Date.now() - from.at)) / did / 60000)
    left = minutes <= 1 ? 'about a minute left' : `about ${minutes.toLocaleString('en')} minutes left`
  })
  const percent = $derived(all ? Math.floor((100 * done) / all) : 0)
  const at = $derived(!all ? 0 : done < all ? 1 : 2)
  const stages = $derived(['Find files', tidy ? 'Read and tidy names' : 'Read songs', 'Group albums', ...(online ? ['Find details online'] : [])])
</script>

<section class="panel card">
  <div class="top">
    <span class="spin" aria-hidden="true"></span>
    <span class="text">
      <b>{all ? 'Reading your music' : 'Looking for music'}</b>
      <span class="small soft">{#if all}{done.toLocaleString('en')} of {all.toLocaleString('en')} songs · {percent}%{#if left} · {left}{/if}.{' '}{/if}You can play songs as they appear.</span>
    </span>
    {#if link}<a class="f" href="/server?tab=Folders">See progress</a>{/if}
  </div>
  <div class="track" role="progressbar" aria-label="Reading your music" aria-valuemin="0" aria-valuemax="100" aria-valuenow={all ? percent : undefined}><span style="width:{percent}%"></span></div>
  <ol aria-label="Stages">
    {#each stages as s, i}
      <li class:past={i < at} class:now={i === at} aria-current={i === at ? 'step' : undefined}><span class="dot" aria-hidden="true">{#if i < at}<Icon name="check" size={14} />{/if}</span>{s}{#if i < at}<span class="hid"> (done)</span>{/if}</li>
    {/each}
  </ol>
  <p class="small soft short">Step {at + 1} of {stages.length}: {stages[at]}</p>
</section>

<style>
  .card { display: flex; flex-direction: column; gap: 14px; padding: 16px 20px }
  .top { display: flex; align-items: center; gap: 14px }
  .text { flex: 1; min-width: 0; display: block }
  b, .text span { display: block }
  b { font-weight: 500; font-size: 16px; line-height: 22px }
  a { display: inline-flex; align-items: center; text-decoration: none; flex: none }
  .spin { width: 20px; height: 20px; flex: none; border-radius: 50%; border: 2px solid rgba(255,255,255,.2); border-top-color: #fff; animation: turn .9s linear infinite }
  @keyframes turn { to { transform: rotate(360deg) } }
  .track { height: 6px; border-radius: 3px; background: rgba(255,255,255,.16); overflow: hidden }
  .track span { display: block; height: 100%; background: #fff; transition: width .4s }
  ol { list-style: none; margin: 0; padding: 0; display: flex; flex-wrap: wrap; gap: 8px 28px; font-size: 13px; line-height: 20px; color: #8f8f8f }
  li { display: flex; align-items: center; gap: 8px }
  .dot { width: 16px; height: 16px; flex: none; border-radius: 50%; border: 2px solid rgba(255,255,255,.28); display: flex; align-items: center; justify-content: center }
  .past { color: #b3b3b3 }
  .past .dot { border: 0; color: #8fe3a5 }
  .now { color: #fff; font-weight: 500 }
  .now .dot { border-color: #fff; background: #fff }
  .short { display: none }
  @media (max-width: 760px) { .card { padding: 14px 16px } ol { display: none } .short { display: block } a { display: none } }
  @media (prefers-reduced-motion: reduce) { .spin { animation: none } }
</style>
