<script lang="ts">
  import { post, type User } from '../api'
  import Logo from '../parts/Logo.svelte'
  let { setup, code, enter }: { setup: boolean; code: boolean; enter: (u: User) => void } = $props()
  let name = $state(''), password = $state(''), key = $state(''), error = $state(''), busy = $state(false)
  async function go(e: SubmitEvent) {
    e.preventDefault()
    busy = true
    error = ''
    try { enter((await post<{ user: User }>(setup ? '/setup' : '/signin', { name, password, code: key })).user) } catch (x) { error = (x as Error).message } finally { busy = false }
  }
</script>

<main class="app">
  <div class="shade" aria-hidden="true"></div>
  <form onsubmit={go}>
    <Logo size={64} />
    {#if setup}<p class="small soft">Step 1 of 2</p>{/if}
    <h1>{setup ? 'Welcome to Grooly' : 'Sign in'}</h1>
    <p class="soft" style="line-height:24px;text-align:center">{setup ? 'Your music, on your own server. Create the owner account to begin. The owner looks after the server and the people on it.' : 'Your music is waiting.'}</p>
    <label>Name<input class="in" autocomplete="username" autocapitalize="off" required maxlength="40" bind:value={name}></label>
    <label>Password<input class="in" type="password" autocomplete={setup ? 'new-password' : 'current-password'} required minlength={setup ? 8 : 1} bind:value={password}>{#if setup}<span class="small soft">At least 8 characters</span>{/if}</label>
    {#if setup && code}<label>Setup code<input class="in" autocomplete="off" required bind:value={key}><span class="small soft">Shown in the server's window or log</span></label>{/if}
    {#if error}<p class="err" role="alert">{error}</p>{/if}
    <button class="p solid" style="justify-content:center;width:100%;padding:0" disabled={busy}>{setup ? 'Create account' : 'Sign in'}</button>
    {#if !setup}<p class="small soft">Forgot it? The owner can give you a new password.</p>{/if}
  </form>
</main>

<style>
  .app { align-items: center; justify-content: center; padding: 32px 20px }
  .shade { position: absolute; inset: 0; background: radial-gradient(60% 60% at 75% 10%, #4a2358, transparent 70%), radial-gradient(60% 70% at 15% 20%, #232a63, transparent 70%); opacity: .8 }
  form { position: relative; width: min(380px, 100%); display: flex; flex-direction: column; align-items: center; gap: 20px }
  label { width: 100%; display: flex; flex-direction: column; gap: 8px; font-size: 15px; font-weight: 500 }
  .small { font-weight: 400 }
</style>
