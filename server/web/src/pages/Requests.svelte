<script lang="ts">
  // Requests for music: the owner sees everyone's, others see their own. One can be opened with ?open=.
  import { get, many, type Request } from '../api'
  import { asks, me, router } from '../state.svelte'
  import Icon from '../parts/Icon.svelte'
  import List from '../parts/Requests.svelte'
  import RequestView from '../parts/RequestView.svelte'
  const query = $derived(new URLSearchParams(router.path.split('?')[1] ?? '')), opened = $derived(query.get('open'))
  $effect(() => { if (query.get('whose') === 'mine') { asks.whose = 'Mine'; asks.show = 'Open'; router.go('/requests', true) } })
  let requests = $state.raw<Request[] | null>(null), error = $state('')
  async function load() { try { requests = await get<Request[]>(me.owner ? '/requests' : '/requests/mine'); error = '' } catch (e) { error = (e as Error).message } }
  const changed = () => { load(); asks.refresh() }
  const arriving = $derived(!!requests?.some((r) => r.coming)) // on its own, so that a new list does not start the effect again
  $effect(() => { if (opened || me.guest) return; asks.changed; load(); const t = setInterval(load, arriving ? 4000 : 15000); return () => clearInterval(t) })
  let listed = false // coming from the list, one goes back to the same place in it
  $effect(() => { if (!opened) listed = true })
  const back = () => (listed ? router.back('/requests') : router.go('/requests', true))
  const files = $derived(me.owner ? (requests?.reduce((n, r) => n + (r.state === 'approved' ? r.files + r.look : 0), 0) ?? 0) : 0)
</script>

{#if me.guest}<header class="head"><h1>Requests</h1></header><p class="empty">Guests cannot ask for music.</p>
{:else if opened}{#key opened}<RequestView id={opened} owner={me.owner} {back} />{/key}
{:else}
<header class="head" style="flex-wrap:wrap"><div><h1>Requests</h1><p style="color:#d0d0d0;text-wrap:balance">{me.owner ? 'Music that people ask for, and how far it is.' : 'Music you asked for, and how far it is.'}</p></div><div class="row" style="gap:10px"><a class="p solid" href="/add"><Icon name="link" size={22} />Add music</a>{#if me.owner}<a class="p" href="/server?tab=Downloads"><Icon name="gear" size={20} />Settings</a>{/if}</div></header>
{#if error}<p class="err" role="alert">{error}</p>{/if}
{#if requests}<List {requests} {changed} />
  {#if files}<a class="panel row files" href="/add?tab=files"><Icon name="file" /><span style="flex:1;min-width:200px">{many(files, 'requested song')} could use a file from you</span><Icon name="fwd" size={20} /></a>{/if}
{:else if !error}<p class="empty" role="status">Reading…</p>{/if}
{/if}

<style>
  .files { text-decoration: none; min-height: 60px }
  .files:hover { background: #282828 }
</style>
