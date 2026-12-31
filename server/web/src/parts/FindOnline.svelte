<script lang="ts">
  // Looks one song up online. Choosing fills the form; nothing is saved here.
  import { clock, put } from '../api'
  import { fits, lengthNote, listed, moves, rows, ticked, type Edit, type Hit } from '../editing'
  import { modal } from '../modal'
  import Cover from './Cover.svelte'
  import Icon from './Icon.svelte'
  import Listen from './Listen.svelte'
  let { e, before, how, covered, artSrc, close, take, allowed }: { e: Edit; before: Record<string, string>; how: Record<string, string>; covered: boolean; artSrc: string; close: () => void; take: (h: Hit, ticks: Set<string>) => void; allowed: () => void } = $props()

  let q = $state(''), found = $state.raw<Hit[] | null>(null), busy = $state(false), slow = $state(false), missed = $state(false), error = $state(''), said = $state(''), turn = 0, stop: AbortController | null = null
  let hit = $state.raw<Hit | null>(null), at = 0, ticks = $state.raw(new Set<string>()), gone = $state.raw(new Set<string>())
  let title = $state<HTMLElement>(), list = $state<HTMLElement>()
  // svelte-ignore state_referenced_locally
  const start = [before.title, before.artist].every((v, i) => v === e.fields[i ? 'artist' : 'title'].value) ? e.query : `${before.title} ${before.artist.split(';')[0]}`.trim()
  q = start

  async function seek(ev?: SubmitEvent) {
    ev?.preventDefault()
    const mine = ++turn, text = q.trim()
    if (!text) return
    stop?.abort()
    stop = new AbortController()
    busy = true
    slow = false
    error = ''
    found = null
    missed = false
    said = 'Looking'
    const late = setTimeout(() => { if (mine === turn) { slow = true; said = 'Still looking' } }, 4000)
    try {
      const r = await fetch(`/api/v1/songs/${e.song.id}/find?q=${encodeURIComponent(text)}`, { signal: stop.signal }).catch((x) => { if (x.name === 'AbortError') throw x; throw new Error('Grooly cannot reach the server.') })
      const v = await r.json().catch(() => null)
      if (mine !== turn) return
      if (!r.ok) throw new Error(v?.error ?? 'Something went wrong.')
      found = v.found
      missed = !!v.missed
      said = found!.length ? `${found!.length} found` : 'Nothing found'
    } catch (x) { if (mine === turn) error = (x as Error).message } finally { clearTimeout(late); if (mine === turn) busy = false }
  }
  // svelte-ignore state_referenced_locally
  if (e.online && q) seek()
  $effect(() => () => { turn++; stop?.abort() })
  async function allow() {
    busy = true
    try { await put('/server', { onlineDetails: true }); allowed(); busy = false; await seek() } catch (x) { error = (x as Error).message; busy = false }
  }

  const l = $derived(hit ? rows(e, before, how, hit, covered).filter((r) => r.k !== 'cover' || !gone.has(hit!.group!)) : [])
  const blanks = $derived(l.filter((r) => r.blank && (r.k !== 'cover' || fits(l, new Set(l.filter((x) => x.blank).map((x) => x.k))))).map((r) => r.k)), every = $derived(l.map((r) => r.k))
  const eq = (a: string[]) => a.length === ticks.size && a.every((k) => ticks.has(k))
  function compare(h: Hit, i: number) { hit = h; at = i; ticks = ticked(rows(e, before, how, h, covered).filter((r) => r.k !== 'cover' || !gone.has(h.group!)), h); setTimeout(() => title?.focus({ preventScroll: true })) }
  function tick(k: string, on: boolean) {
    const t = new Set(ticks)
    if (on) t.add(k); else t.delete(k)
    if (k === 'album' && !fits(l, t)) t.delete('cover')
    ticks = t
  }
  const lost = (g: string) => { gone = new Set([...gone, g]); if (hit?.group === g) tick('cover', false) }
  function back() { hit = null; setTimeout(() => (list?.children[at]?.firstElementChild as HTMLElement)?.focus()) }
  const kind = (h: Hit) => ({ compilation: 'a compilation', soundtrack: 'a soundtrack', single: 'a single' })[h.kind]
  const sent = $derived(listed(['MusicBrainz', ...(e.apple ? ['Apple'] : [])]))
</script>

<dialog use:modal={{ esc: () => (hit ? back() : close()), first: () => title?.focus({ preventScroll: true }) }} class="ed over" aria-labelledby="fo-h">
  <div class="ed-top"><span class="row" style="gap:4px;flex-wrap:nowrap">{#if hit}<button type="button" class="i" style="width:48px;height:48px;margin-left:-14px" aria-label="Back to the results" onclick={back}><Icon name="back" /></button>{/if}<h2 id="fo-h" tabindex="-1" bind:this={title}>{hit ? 'Choose what to use' : 'Find online'}</h2></span><button type="button" class="i" style="width:48px;height:48px" aria-label="Close" onclick={close}><Icon name="x" /></button></div>
  <p class="hid" role="status">{said}</p>
  {#if !e.online}
    <div class="ed-body"><p class="soft">Finding details online is off on this server. If you switch it on, Grooly also looks up songs that lack details by itself. It sends their names and lengths to music databases, never the files.</p>{#if error}<p class="err" role="alert">{error}</p>{/if}</div>
    <div class="ed-end"><button type="button" class="p" onclick={close}>Not now</button><button type="button" class="p solid" disabled={busy} onclick={allow}>Switch it on</button></div>
  {:else}
    <div class="ed-body" hidden={!!hit}>
      <form class="seek" onsubmit={seek}><div class="ed-field"><label><span>Song, singer, album or a link</span><input type="search" bind:value={q} autocomplete="off" maxlength="500"></label></div><button class="p solid" disabled={!q.trim()}>Search</button></form>
      {#if !hit}<Listen id={e.song.id} ms={e.song.ms} label="Your song, {clock(e.song.ms)} long" />{/if}
      <div class="got">
        {#if missed && found}<div class="ed-state missed"><Icon name="alert" /><div><b>One of the music databases is busy</b>{found.length ? 'Albums, years and covers may be missing below.' : 'There may be more to find.'} Search again in a minute.</div></div>{/if}
        {#if busy}<p class="soft">{slow ? 'Still looking. The music databases are slow today.' : 'Looking…'}</p>
        {:else if error}<div class="ed-state warn" role="alert"><Icon name="alert" /><div><b>{error}</b>You can also type the details yourself.<br><button type="button" class="p solid" onclick={() => seek()}>Try again</button></div></div>
        {:else if found && !found.length}<p class="soft">Nothing found. Try only the song and the singer, or paste a YouTube or Spotify link. You can also type the details yourself.</p>
        {:else if found}
          <ul bind:this={list}>{#each found as h, i}<li><button type="button" class="opt" onclick={() => compare(h, i)}>
            <span class="art">{#if h.group && e.covers && !gone.has(h.group)}<img src="/api/v1/covers/{h.group}" alt="" loading="lazy" onerror={() => lost(h.group!)}>{:else}<Cover size={64} r={8} />{/if}</span>
            <span><b>{h.title}</b><small>{h.artists.join(', ')}</small>{#if h.album}<small>{h.album}{h.year ? `, ${h.year}` : ''}{kind(h) ? `, ${kind(h)}` : ''}</small>{/if}{#if h.off || !h.far}<small class={h.far ? 'far' : Math.abs(h.off) <= 2500 ? 'near' : ''}>{lengthNote(h.off)}{h.far ? ', likely not yours' : ''}</small>{/if}</span><Icon name="fwd" size={20} /></button></li>{/each}</ul>
        {/if}
      </div>
      <p class="small soft">These words and the song’s length go to {sent}, and the words also to LRCLIB. A link is opened at its own site. Your file is never sent.</p>
    </div>
    {#if hit}
      <div class="ed-body">
        <p class="soft small">{hit.title}{hit.album ? `, from ${hit.album}` : ''}. Found at {listed(hit.sources)}.</p>
        <Listen id={e.song.id} ms={e.song.ms} label="Your song, {clock(e.song.ms)} long" />
        {#if hit.far}<div class="ed-state warn"><Icon name="alert" /><div><b>This is probably another song</b>It is {lengthNote(hit.off)} than yours, so nothing is ticked.</div></div>{/if}
        {#if l.length}
          <div class="row" style="gap:8px"><span class="soft small">Tick</span>{#if blanks.length}<button type="button" class="f" aria-pressed={eq(blanks)} onclick={() => (ticks = new Set(blanks))}>Empty only ({blanks.length})</button>{/if}<button type="button" class="f" aria-pressed={eq(every)} onclick={() => (ticks = new Set(every))}>All ({every.length})</button></div>
          <div class="diff"><div class="cap" aria-hidden="true"><span>Now</span><span>New</span></div>
            {#each l as r (r.k)}
              {@const moving = moves([r], ticks)}
              <label><input type="checkbox" class="ed-tick" checked={ticks.has(r.k)} onchange={(ev) => tick(r.k, ev.currentTarget.checked)}><span><small>{r.label}{r.note ? ' · ' + r.note : ''}</small>
                <span class="vals">{#if r.k === 'cover'}<span class="pic">{#if artSrc}<img src={artSrc} alt="Now: your cover">{:else}<Cover id={covered ? e.albumId : '0'} size={56} r={6} />{/if}</span><Icon name="fwd" size={16} /><span class="pic"><img src="/api/v1/covers/{hit.group}" alt="New: the cover of {hit.album}" onerror={() => lost(hit!.group!)}></span>
                  {:else}<span class="was">{r.was || 'Empty'}</span><Icon name="fwd" size={16} /><span>{r.to}</span>{/if}</span>
                {#if moving}<small class="warned">Moves only this song to another album</small>{/if}
                {#if r.k === 'year' && ticks.has('year') && e.albumSongs > 1 && !moves(l, ticks)}<small>For all {e.albumSongs} songs of the album</small>{/if}
                {#if r.k === 'cover' && ticks.has('cover')}<small class:warned={!fits(l, ticks)}>{fits(l, ticks) ? 'For the whole album' : `This is the cover of “${hit.album}”, not of the album your song is on`}</small>{/if}
              </span></label>
            {/each}</div>
        {:else}<div class="ed-state"><Icon name="check" /><div><b>Nothing new here</b>Your song has all of these details already.</div></div>{/if}
      </div>
      <div class="ed-end"><button type="button" class="p" onclick={back}>Back</button>{#if l.length}<button type="button" class="p solid" disabled={!ticks.size} onclick={() => take(hit!, ticks)}>{ticks.size ? `Use ${ticks.size} ${ticks.size === 1 ? 'detail' : 'details'}` : 'Tick a detail first'}</button>{/if}</div>
    {/if}
  {/if}
</dialog>

<style>
  .ed-body[hidden] { display: none }
  .seek { display: grid; grid-template-columns: minmax(0, 1fr) auto; gap: 10px; align-items: center }
  .got { min-height: 120px }
  .missed { margin-bottom: 14px }
  ul { list-style: none; margin: 0; padding: 0; display: grid; gap: 10px }
  .opt { width: 100%; border: 0; text-align: left; display: grid; grid-template-columns: 64px minmax(0, 1fr) 24px; gap: 14px; align-items: center; padding: 10px; border-radius: 14px; background: #333; color: #fff; cursor: pointer; font: 400 16px Roboto, system-ui, sans-serif }
  .opt:hover { background: #3f3f3f }
  .opt span { min-width: 0; overflow-wrap: anywhere }
  .art img { width: 64px; height: 64px; border-radius: 8px; object-fit: cover; display: block; background: #2c2c2c }
  .opt b { display: block; font-weight: 500; line-height: 21px }
  small { display: block; font-size: 14px; line-height: 19px; color: #c4c4c4 }
  .near { color: #8fe3a5 } .far { color: #ffb4a8 }
  .cap { display: grid; grid-template-columns: minmax(0, 1fr) 16px minmax(0, 1fr); gap: 10px; padding: 0 0 6px 38px; font-size: 14px; font-weight: 700 }
  .cap span:last-child { grid-column: 3 }
  .diff label { display: grid; grid-template-columns: 24px minmax(0, 1fr); gap: 14px; align-items: start; padding: 12px 0; border-top: 1px solid rgba(255,255,255,.14); cursor: pointer; min-height: 48px }
  .vals { display: grid; grid-template-columns: minmax(0, 1fr) 16px minmax(0, 1fr); gap: 10px; align-items: center; line-height: 21px; overflow-wrap: anywhere }
  .vals > * { min-width: 0 }
  .was { color: #b8b8b8 }
  .pic img { width: 56px; height: 56px; border-radius: 6px; object-fit: cover; display: block; background: #2c2c2c }
  .warned { color: #f0c674 }
  @media (max-width: 420px) { .seek { grid-template-columns: minmax(0, 1fr) } }
</style>
