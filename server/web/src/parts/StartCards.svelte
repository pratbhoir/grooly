<script lang="ts">
  // A few things worth doing first. Each can be closed, on all devices at once.
  import { tick } from 'svelte'
  import { del, put } from '../api'
  import type { HomeInfo, Tip } from '../home'
  import { me, notes, trying } from '../state.svelte'
  import Icon from './Icon.svelte'
  let { h, tips, choose, closed }: { h: HomeInfo; tips: Tip[]; choose: () => void; closed: (l: Tip[]) => void } = $props()
  const cards = $derived({
    pick: { icon: 'heart', color: '#4a1836', title: 'Choose artists you like', text: 'They become your favourites, and Grooly makes a first list from them.', button: 'Choose artists', href: '', later: 'Closed. You can still press the heart on an artist’s page.' },
    bring: h.links ? { icon: 'link', color: '#0f3d4a', title: 'Bring a playlist', text: `Paste a link from Spotify or YouTube Music. Songs that are here play at once. The rest becomes a request${me.owner ? '' : ', which the owner can see'}.`, button: 'Paste a link', href: '/add', later: 'Closed. You find it under Requests, Add music.' } as const
      : { icon: 'save', color: '#0f3d4a', title: 'Bring a list of songs', text: `Paste the names of songs. The ones that are here play at once. The rest becomes a request${me.owner ? '' : ', which the owner can see'}.`, button: 'Paste a list', href: '/add?tab=list', later: 'Closed. You find it under Requests, Add music.' } as const,
    phone: { icon: 'phone', color: '#4a2a12', title: 'Connect your phone', text: 'Scan one code in the Grooly app, and you are signed in. You can also keep music on the phone for the road.', button: 'Show the code', href: '/settings?tab=Devices', later: 'Closed. You find it in Settings, under Devices.' },
  } as const)
  let box = $state<HTMLElement>()
  async function shut(t: Tip) {
    if (!(await trying(() => put('/tips/' + t).then(() => true)))) return
    closed([...h.closed, t])
    notes.say(cards[t].later, { label: 'Undo', run: async () => {
      if (!(await trying(() => del('/tips/' + t).then(() => true)))) return
      closed(h.closed.filter((x) => x !== t))
      await tick()
      document.getElementById('tip-' + t)?.focus()
    } })
    await tick();
    (box?.querySelector<HTMLElement>('.shut') ?? document.querySelector<HTMLElement>('.main h1'))?.focus({ preventScroll: true })
  }
</script>

<section class="cards" aria-label="Good to know" bind:this={box}>{#each tips as t (t)}{@const c = cards[t]}
  <div class="tip" style="background:{c.color}"><span class="pic"><Icon name={c.icon} size={28} /></span>
    <div class="text"><h2>{c.title}</h2><p class="small">{c.text}</p>{#if c.href}<a class="p" id="tip-{t}" href={c.href}>{c.button}</a>{:else}<button type="button" class="p" id="tip-{t}" onclick={choose}>{c.button}</button>{/if}</div>
    <button type="button" class="i shut" aria-label="Close: {c.title}" title="Close" onclick={() => shut(t)}><Icon name="x" size={20} /></button></div>{/each}</section>

<style>
  .cards { display: grid; grid-template-columns: repeat(auto-fit, minmax(min(320px, 100%), 1fr)); gap: 16px }
  .tip { position: relative; display: flex; gap: 18px; align-items: center; border-radius: 20px; padding: 20px 56px 20px 20px; min-width: 0 }
  .pic { width: 60px; height: 60px; border-radius: 14px; background: rgba(255,255,255,.14); display: grid; place-items: center; flex: none }
  .text { min-width: 0 }
  h2 { font-size: 18px; line-height: 24px }
  .small { color: #e6e6e6; margin-top: 2px }
  .p { margin-top: 12px; padding: 0 20px; background: rgba(255,255,255,.16) }
  .shut { position: absolute; right: 6px; top: 6px; width: 44px; height: 44px }
  @media (max-width: 760px) { .tip { gap: 14px; padding: 18px 48px 18px 16px; align-items: flex-start } .pic { width: 48px; height: 48px } }
</style>
