<script lang="ts">
  import { day, del, get, post, put } from '../api'
  import { me, notes, over, player, router, trying } from '../state.svelte'
  import About from '../parts/About.svelte'
  import Icon from '../parts/Icon.svelte'
  import Load from '../parts/Load.svelte'
  import Pair from '../parts/Pair.svelte'
  import Playback from '../parts/Playback.svelte'
  import Switch from '../parts/Switch.svelte'
  import Tabs from '../parts/Tabs.svelte'
  type D = { id: string; name: string; seen: number; this: boolean }
  let tab = $state<'You' | 'Playback' | 'Devices'>(new URLSearchParams(router.path.split('?')[1]).get('tab') === 'Devices' ? 'Devices' : 'You'), again = $state(0), keep = $state(true)
  if (!me.guest) get<{ history: boolean }>('/me').then((v) => (keep = v.history)).catch(() => {})
  const roles = { owner: 'Server owner', member: 'Member', child: 'Child', guest: 'Guest' }
  let old = $state(''), fresh = $state(''), error = $state(''), changing = $state(false)
  async function change(e: SubmitEvent) {
    e.preventDefault()
    error = ''
    try { await post('/password', { old, new: fresh }); changing = false; old = fresh = ''; notes.say('Password changed. Your other devices are signed out.') } catch (x) { error = (x as Error).message }
  }
  const out = () => trying(async () => { player.clear(); await post('/signout'); location.href = '/' })
  const clear = () => (over.ask = { title: 'Clear your history?', text: 'Your plays, stats and mixes start again from nothing. This cannot be undone. Favourites and playlists stay.', button: 'Clear history', run: async () => { await del('/history'); notes.say('History cleared') } })
</script>

<header class="head" style="flex-wrap:wrap"><div><h1>Settings</h1><p style="color:#d0d0d0">These are yours. They do not change anyone else’s Grooly.</p></div>{#if me.owner}<a class="p" href="/server"><Icon name="server" size={22} />Manage this server</a>{/if}</header>
<Tabs label="Settings" tabs={[['You', 'You'], ['Playback', 'Playback'], ['Devices', 'Devices']]} bind:value={tab} />
{#if tab === 'You'}
  <div class="two">
    <section class="sec"><h2>Account</h2><div>
      <div class="set"><span class="t"><b>{me.user?.name}</b><span class="small soft">{roles[me.user!.role]}</span></span></div>
      {#if !me.guest}<div class="set"><span class="t"><b>Password</b><span class="small soft">Changing it signs out your other devices</span></span>{#if !changing}<button type="button" class="f" onclick={() => (changing = true)}>Change</button>{/if}</div>
        {#if changing}<form class="sec panel" onsubmit={change}><label>Old password<input class="in" type="password" autocomplete="current-password" required bind:value={old}></label><label>New password<input class="in" type="password" autocomplete="new-password" minlength="8" required bind:value={fresh}></label>{#if error}<p class="err" role="alert">{error}</p>{/if}<div class="row"><button class="p solid">Save</button><button type="button" class="p" onclick={() => (changing = false)}>Cancel</button></div></form>{/if}{/if}
      <div class="set"><span class="t"><b>Sign out</b><span class="small soft">On this browser only</span></span><button type="button" class="f" onclick={out}>Sign out</button></div></div></section>
    {#if !me.guest}<section class="sec"><h2>Listening</h2><div>
      <div class="set"><span class="t"><b>Your listening</b><span class="small soft">Time, top artists, albums and songs</span></span><a class="f open" href="/stats">Open</a></div>
      <Switch title="Keep my history" sub="Needed for suggestions and your listening page" on={keep} set={(v) => { keep = v; trying(() => put('/me', { history: v })) }} />
      <div class="set"><span class="t"><b>Clear history</b><span class="small soft">Removes your plays from this server</span></span><button type="button" class="f" onclick={clear}>Clear</button></div></div></section>{/if}
  </div>
  <About />
{:else if tab === 'Playback'}<Playback />
{:else}
  <div class="two"><section class="sec"><h2>Phone app</h2><Pair {again} joined={() => again++} /></section>
  <section class="sec"><h2>Signed in</h2>  <Load path="/devices" {again}>{#snippet show(l: D[])}<div>{#each l as d (d.id)}<div class="set"><Icon name={/Android|iPhone/.test(d.name) ? 'phone' : 'web'} size={26} /><span class="t"><b>{d.name}</b><span class="small soft">{d.this ? 'This device' : 'Last used ' + day(d.seen)}</span></span>{#if !d.this}<button type="button" class="f" onclick={async () => { await trying(() => del('/devices/' + d.id), 'Signed out'); again++ }}>Sign out</button>{/if}</div>{/each}</div>{/snippet}</Load></section></div>
{/if}

<style>
  .t { flex: 1; min-width: 0; display: flex; flex-direction: column }
  b { font-size: 16px; line-height: 22px; font-weight: 500 }
  label { display: flex; flex-direction: column; gap: 8px; font-size: 15px; font-weight: 500 }
  .open { display: inline-flex; align-items: center; text-decoration: none }
</style>
