<script lang="ts">
  // What this is, and where it comes from: the last part of everybody's settings.
  import { get } from '../api'
  import { browserOf, repo, reportAt } from '../about'
  import Icon from './Icon.svelte'
  import Logo from './Logo.svelte'
  import Sheet from './Sheet.svelte'
  let version = $state(''), telling = $state(false)
  get<{ version: string }>('/hello').then((h) => (version = h.version)).catch(() => {})
  const versions = $derived(`Grooly${version ? ' ' + version : ''}, ${browserOf(navigator.userAgent)}`)
  const tell = [['alert', 'Report a problem', 'Something does not work as it should'], ['idea', 'Share an idea', 'Or ask a question, in Discussions']] as const
</script>

{#snippet words(title: string, sub: string)}<span class="t"><b>{title}</b><span class="small soft">{sub}</span></span>{/snippet}
{#snippet out()}<span class="soft end"><Icon name="away" size={20} /><span class="hid">, opens GitHub</span></span>{/snippet}

<section class="sec" aria-labelledby="about"><h2 id="about">About</h2><div class="two">
  <div class="panel card"><div class="who"><span class="mark"><Logo size={46} /></span><div><strong>Grooly {version}</strong><span class="small soft">Your music. Your groove.</span></div></div>
    <p>Free software, made in the open. Grooly opens GitHub only when you choose a link.</p></div>
  <div>
    <a class="set" href={repo} target="_blank" rel="noopener noreferrer"><Icon name="github" />{@render words('Source code on GitHub', 'Free and open. Stars are welcome')}{@render out()}</a>
    <a class="set" href="{repo}/releases" target="_blank" rel="noopener noreferrer"><Icon name="fresh" />{@render words('What’s new', 'The changes in each version')}{@render out()}</a>
    <button type="button" class="set" aria-haspopup="dialog" onclick={() => (telling = true)}><Icon name="lyrics" />{@render words('Report a problem or share an idea', 'On GitHub, with a free account there')}<span class="soft end"><Icon name="fwd" size={20} /></span></button>
    <a class="set" href="{repo}/blob/main/LICENSE" target="_blank" rel="noopener noreferrer"><Icon name="file" />{@render words('Licences', 'Server and web player: AGPL-3.0')}{@render out()}</a>
  </div></div></section>

{#if telling}<Sheet title="What would you like to share?" sub="GitHub opens next. What you write there is public." close={() => (telling = false)}>
  <div class="ways">{#each tell as [icon, title, sub] (icon)}<a class="way" href={icon === 'alert' ? reportAt(versions) : repo + '/discussions'} target="_blank" rel="noopener noreferrer" onclick={() => (telling = false)}><Icon name={icon} />{@render words(title, sub)}{@render out()}</a>{/each}</div>
  <p class="small" style="color:#c4c4c4"><b class="with">Filled in for you in a problem report</b>{versions}. Never your server’s address, your name or your music.</p>
</Sheet>{/if}

<style>
  .two { align-items: stretch; row-gap: 14px }
  .card { display: flex; flex-direction: column; justify-content: center; gap: 26px; padding: 24px }
  .card p { font-size: 15px; line-height: 22px; color: #d0d0d0 }
  .who { display: flex; align-items: center; gap: 18px }
  .mark { flex: none; width: 88px; height: 88px; border-radius: 20px; background: #000; border: 1px solid rgba(255,255,255,.2); display: grid; place-items: center }
  strong { display: block; font-size: 28px; line-height: 36px; min-height: 36px }
  .set { width: 100%; border-width: 1px 0 0; border-style: solid; border-color: rgba(255,255,255,.12); background: none; color: #fff; font: inherit; text-align: left; text-decoration: none; cursor: pointer }
  .set:hover b, .way:hover b { text-decoration: underline; text-underline-offset: 4px }
  .t { flex: 1; min-width: 0; display: flex; flex-direction: column }
  b { font-size: 16px; line-height: 22px; font-weight: 500 }
  .end { display: flex }
  .ways { display: flex; flex-direction: column; gap: 10px }
  .way { display: flex; align-items: center; gap: 14px; min-height: 68px; padding: 12px 16px; border-radius: 14px; background: rgba(255,255,255,.09); color: #fff; text-decoration: none }
  .way:hover { background: rgba(255,255,255,.15) }
  .with { display: block; font-size: 14px; line-height: 20px; color: #fff }
  @media (max-width: 760px) { .card { padding: 20px } .mark { width: 72px; height: 72px; border-radius: 16px } strong { font-size: 24px; line-height: 32px; min-height: 32px } }
</style>
