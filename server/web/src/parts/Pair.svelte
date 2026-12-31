<script lang="ts">
  // Shows a code that signs in the phone app without typing anything.
  import { onDestroy, untrack } from 'svelte'
  import { get, post } from '../api'
  import { notes } from '../state.svelte'
  import Icon from './Icon.svelte'
  type Spot = { address: string; size: number; qr: string }
  type D = { id: string; name: string }
  // Counts up when the list of devices has changed.
  let { joined, again }: { joined: () => void; again: number } = $props()
  let spots = $state.raw<Spot[]>([]), at = $state(0), left = $state(0), error = $state(''), one = $state(false)
  let ends = 0, known = new Set<string>(), clock: ReturnType<typeof setInterval> | undefined, n = 0
  const spot = $derived(spots[at])
  async function devices() {
    const l = await get<D[]>('/devices')
    one = l.some((d) => d.name.startsWith('Grooly app'))
    return l
  }
  $effect(() => { again; untrack(() => devices().catch(() => {})) })
  async function show() {
    error = ''
    try {
      known = new Set((await devices()).map((d) => d.id))
      const v = await post<{ addresses: Spot[]; seconds: number }>('/pair', { address: location.origin })
      spots = v.addresses
      at = 0
      ends = Date.now() + v.seconds * 1000
      left = v.seconds
      clearInterval(clock)
      clock = setInterval(tick, 1000)
    } catch (e) { error = (e as Error).message }
  }
  async function tick() {
    left = Math.max(0, Math.ceil((ends - Date.now()) / 1000))
    if (!left) return stop()
    if (++n % 3) return
    const l = await devices().catch(() => [] as D[])
    if (spots.length && l.some((d) => !known.has(d.id))) { stop(); notes.say('Your phone is connected'); joined() }
  }
  function stop() { clearInterval(clock); spots = [] }
  onDestroy(() => clearInterval(clock))
</script>

<section class="panel pair">
  {#if spot}
    <svg viewBox="-4 -4 {spot.size + 8} {spot.size + 8}" role="img" aria-label="Code to scan with the Grooly app" shape-rendering="crispEdges"><path fill="#fff" d="M-4-4h{spot.size + 8}v{spot.size + 8}h-{spot.size + 8}z" /><path fill="#000" d={spot.qr} /></svg>
    <div class="say">
      <h2>Scan this with the Grooly app</h2>
      <p>Open Grooly on your phone, choose <b>Scan code</b> and point the camera here. The phone has to be on the same network as this server.</p>
      {#if spots.length > 1}<label>This computer has several addresses. Try another if the phone cannot connect.<select class="in" bind:value={at}>{#each spots as s, i}<option value={i}>{s.address}</option>{/each}</select></label>{:else}<p class="small soft">{spot.address}</p>{/if}
      <div class="row"><button type="button" class="f" onclick={stop}>Close</button><span class="small soft">Works once, for {Math.floor(left / 60)}:{String(left % 60).padStart(2, '0')} more</span></div>
    </div>
  {:else}
    <Icon name="phone" size={36} />
    <div class="say"><h2>{one ? 'Connect another phone' : 'Connect your phone'}</h2><p class="soft">Signs in the Grooly app as you, without typing an address or password.</p>{#if error}<p class="err" role="alert">{error}</p>{/if}</div>
    <button type="button" class="p solid" onclick={show}>Show code</button>
  {/if}
</section>

<style>
  .pair { display: flex; gap: 24px; align-items: center; flex-wrap: wrap }
  .say { flex: 1; min-width: min(260px, 100%); display: flex; flex-direction: column; gap: 10px }
  h2 { font-size: 20px; line-height: 26px }
  svg { width: 232px; max-width: 100%; border-radius: 12px; flex: none }
  label { display: flex; flex-direction: column; gap: 8px; font-size: 14px; line-height: 20px }
</style>
