<script lang="ts">
  import { clock, long, many, post, type Song } from '../api'
  import { lyrics, type Line } from '../lyrics.svelte'
  import { likes, me, notes, over, player, prefs, router, songMenu } from '../state.svelte'
  import CastButton from '../parts/CastButton.svelte'
  import CheckAgain from '../parts/CheckAgain.svelte'
  import Cover from '../parts/Cover.svelte'
  import Glow from '../parts/Glow.svelte'
  import HeartCover from '../parts/HeartCover.svelte'
  import Icon from '../parts/Icon.svelte'
  import Seek from '../parts/Seek.svelte'
  import Script from '../parts/Script.svelte'
  import Sleep from '../parts/Sleep.svelte'
  import SongRow from '../parts/SongRow.svelte'
  import Tabs from '../parts/Tabs.svelte'
  let tab = $state<'Lyrics' | 'Next'>(location.search === '?next' ? 'Next' : 'Lyrics')
  const s = $derived(player.song)
  $effect(() => { if (s) lyrics.load(s.id); else router.go('/', true) })
  let heart = $state<HTMLElement>(), flying = $state(false)
  function press(s: Song) { // the button; the first time, it mentions the quicker way
    likes.toggle(s)
    if (!likes.is(s)) return
    try { if (localStorage.getItem('grooly.twice')) return; localStorage.setItem('grooly.twice', '1') } catch { return }
    notes.say(matchMedia('(pointer: coarse)').matches ? 'Tip: double-tap the cover to do this' : 'Tip: double-click the cover to do this')
  }
  // Where the music comes from, without saying anything twice.
  const from = $derived.by(() => { const f = player.from; return f && { ...f, kind: f.kind === 'list' ? '' : f.kind, title: f.kind === 'search' ? f.title.replace(/^Search: /, '') : f.title } })
  let box = $state<HTMLElement>(), held = 0
  $effect(() => { // keep the sung line in view, unless the person is reading elsewhere
    const el = box?.querySelector<HTMLElement>(`[data-i="${lyrics.now}"]`)
    if (box && el && Date.now() > held) box.scrollTo({ top: el.offsetTop - box.clientHeight / 3, behavior: matchMedia('(prefers-reduced-motion: reduce)').matches ? 'auto' : 'smooth' })
  })
  const hold = () => (held = Date.now() + 4000)
  const repeats = { off: 'all', all: 'one', one: 'off' } as const
  const shown = $derived(player.queue.slice(player.index, player.index + 100)), rest = $derived(player.queue.slice(player.index + 1))

  // ---------- The queue
  const keep = () => (over.ask = { title: 'Keep the queue as a playlist', text: many(player.queue.length, 'song') + ', in the order they play.', field: 'Name', value: player.from?.title.replace(/^Search: /, '') ?? '', button: 'Keep', run: async (name) => {
    const r = await post<{ id: string }>('/playlists', { name, songs: player.queue.map((s) => s.id) })
    me.refresh()
    notes.say('Kept as a playlist', { label: 'Open', run: () => router.go('/playlist/' + r.id) })
  } })
  const queueMenu = (e: MouseEvent) => over.open(e, [
    ...(me.guest ? [] : [{ icon: 'save' as const, label: 'Add all to a playlist', run: () => (over.adding = player.queue.map((s) => s.id)) }]),
    { icon: 'trash', label: 'Clear what comes next', run: () => player.clearNext() },
  ])
  const keysOf = new WeakMap<Song, number>()
  let made = 0
  const key = (s: Song) => { let k = keysOf.get(s); if (!k) keysOf.set(s, (k = ++made)); return k }
  let queue = $state<HTMLElement>(), held2 = $state.raw<Song | null>(null)
  const placeOf = (s: Song) => player.queue.indexOf(s)
  function drag(e: PointerEvent, s: Song) {
    if (e.button) return
    e.preventDefault()
    held2 = s
    let y = e.clientY
    const step = () => {
      const row = document.elementsFromPoint(queue!.getBoundingClientRect().left + 60, y).find((x) => x instanceof HTMLElement && x.dataset.q) as HTMLElement | undefined
      const to = row ? +row.dataset.q! : -1, from = placeOf(s)
      if (to > player.index && to !== from) {
        const r = row!.getBoundingClientRect() // past its middle, so rows do not jump back and forth
        if (to > from ? y > r.top + r.height / 2 : y < r.top + r.height / 2) player.move(from, to)
      }
    }
    const moved = (m: PointerEvent) => { y = m.clientY; step() }
    const roll = setInterval(() => { // near an edge the list moves on by itself
      const b = queue!.getBoundingClientRect(), top = Math.max(b.top, 0), end = Math.min(b.bottom, innerHeight), d = y < top + 56 ? -9 : y > end - 56 ? 9 : 0
      if (!d) return
      if (queue!.scrollHeight > queue!.clientHeight + 2) queue!.scrollBy(0, d); else scrollBy(0, d)
      step()
    }, 16)
    const end = () => { clearInterval(roll); held2 = null; removeEventListener('pointermove', moved); removeEventListener('pointerup', end); removeEventListener('pointercancel', end) }
    addEventListener('pointermove', moved)
    addEventListener('pointerup', end)
    addEventListener('pointercancel', end)
  }
  function byKey(e: KeyboardEvent, s: Song) {
    const d = e.key === 'ArrowUp' ? -1 : e.key === 'ArrowDown' ? 1 : 0, from = placeOf(s), b = e.currentTarget as HTMLElement
    if (!d) return
    e.preventDefault()
    if (from + d > player.index) { player.move(from, from + d); requestAnimationFrame(() => { b.focus(); b.scrollIntoView({ block: 'nearest' }) }) }
  }
</script>

{#snippet words(l: Line)}{l.text || (lyrics.timed ? '♪' : '\u00a0')}{#if l.was}<span class="was" dir="auto">{l.was}</span>{/if}{/snippet}
<svelte:window onkeydown={(e) => { if (e.key === 'Escape' && !e.defaultPrevented && !over.busy) router.back() }} />
{#if s}
<div class="app full">
  <Glow id={s.albumId} full />
  <header><button type="button" class="i b" aria-label="Close the player" onclick={() => router.back()}><Icon name="down" size={28} /></button><div class="from">{#if from}<p>Playing from {from.kind}</p><a class="cut" href={from.href}>{from.title}</a>{/if}</div><div class="ends2"><Sleep wide size={24} box={48} /><CastButton size={24} box={48} /><button type="button" class="i b" aria-label="More" aria-haspopup="menu" onclick={(e) => over.open(e, songMenu(s))}><Icon name="more" /></button></div></header>
  <main>
    <section class="left" aria-label="Player">
      <div class="art"><HeartCover of={s.id} on={likes.is(s)} toggle={me.guest ? undefined : () => likes.toggle(s)} button={heart} bind:flying><Cover id={s.albumId} size="100%" r={10} lazy={false} shadow /></HeartCover></div>
      <div class="row" style="flex-wrap:nowrap"><div style="flex:1;min-width:0"><h1 class="cut">{s.title}</h1><a class="cut by" href="/artist/{s.artistId}">{s.artist}</a></div>{#if !me.guest}<button type="button" class="i b" aria-label={likes.is(s) ? 'Remove from favourites' : 'Add to favourites'} bind:this={heart} onclick={() => press(s)}><Icon name={likes.is(s) && !flying ? 'heartf' : 'heart'} size={28} /></button>{/if}</div>
      <div><Seek h={5} /><div class="ends"><span>{clock(player.time)}</span><span>{clock(player.length)}</span></div></div>
      <div class="keys"><button type="button" class="i b" class:on={player.shuffle} aria-label="Shuffle" aria-pressed={player.shuffle} onclick={() => player.setShuffle(!player.shuffle)}><Icon name="shuffle" /></button><button type="button" class="i b" aria-label="Previous song" onclick={() => player.prev()}><Icon name="prev" size={32} /></button><button type="button" class="i solid" style="width:76px;height:76px" aria-label={player.playing ? 'Pause' : 'Play'} onclick={() => player.toggle()}><Icon name={player.playing ? 'pause' : 'play'} size={38} /></button><button type="button" class="i b" aria-label="Next song" disabled={player.ended} onclick={() => player.next()}><Icon name="next" size={32} /></button><button type="button" class="i b" class:on={player.repeat !== 'off'} aria-label="Repeat: {player.repeat === 'one' ? 'this song' : player.repeat}" onclick={() => { player.repeat = repeats[player.repeat]; player.save() }}><Icon name={player.repeat === 'one' ? 'repeat1' : 'repeat'} /></button></div>
      {#if player.cast.speaker}<button type="button" class="p there" aria-haspopup="dialog" onclick={() => (over.cast = true)}><Icon name={player.cast.speaker.kind} size={20} /><span class="cut">{player.cast.state === 'connecting' ? 'Connecting to' : 'Playing on'} {player.cast.speaker.name}</span></button>{/if}
    </section>
    <section class="right2">
      <div class="head"><Tabs label="Show" tabs={[['Lyrics', 'Lyrics'], ['Next', 'Up next']]} bind:value={tab} />{#if tab === 'Lyrics' && lyrics.state === 'ready'}<a class="p" href="/sing"><Icon name="mic" size={22} />Sing</a>{:else if tab === 'Next'}<div class="row" style="gap:6px;flex-wrap:nowrap">{#if !me.guest}<button type="button" class="p" aria-label="Keep as a playlist" onclick={keep}><Icon name="save" size={22} />Keep<span class="hide" style="margin-left:-5px">as a playlist</span></button>{/if}<button type="button" class="i b" aria-label="More for the queue" aria-haspopup="menu" onclick={queueMenu}><Icon name="more" /></button></div>{/if}</div>
      {#if tab === 'Lyrics'}
        {#if lyrics.foreign && lyrics.state === 'ready'}<div class="script"><Script /></div>{/if}
        <!-- svelte-ignore a11y_no_noninteractive_tabindex -->
        <div class="words" class:plain={!lyrics.timed} bind:this={box} onwheel={hold} ontouchmove={hold} tabindex="0" role="region" aria-label="Lyrics">
          {#if lyrics.state === 'ready'}{#if !lyrics.timed}<div class="note"><span class="small soft">These words have no times, so they do not move with the song.</span><CheckAgain /></div>{/if}{#each lyrics.lines as l, i}{#if lyrics.timed}<button type="button" dir="auto" data-i={i} class:now={i === lyrics.now} class:gone={i < lyrics.now} aria-current={i === lyrics.now} onclick={() => { held = 0; player.seek(l.at) }}>{@render words(l)}</button>{:else}<p dir="auto">{@render words(l)}</p>{/if}{/each}
          {:else if lyrics.state === 'loading'}<p class="msg">Looking for the words…</p>{:else if lyrics.state === 'music'}<p class="msg">♪ This song has no words.</p><div class="note"><CheckAgain /></div>{:else if lyrics.state === 'none'}<p class="msg">No lyrics for this song.</p><div class="note"><CheckAgain /></div>{#if me.owner}<p class="soft">Grooly reads lyrics inside the song or in an .lrc file beside it. It can also look online: see This server.</p>{/if}{:else}<p class="msg">The lyrics could not be loaded.</p>{/if}
        </div>
      {:else}
        <p class="soft2">{rest.length ? `${many(rest.length, 'song')} to come, ${long(rest.reduce((n, x) => n + x.ms, 0))}.` : 'Nothing comes after this song.'}{player.shuffle && prefs.apart && rest.length > 1 ? ' Shuffled, with each artist’s songs apart.' : ''}</p>
        <ol class="list queue" bind:this={queue}>{#each shown as q, i (key(q))}<div class="line" class:held={q === held2} data-q={player.index + i} role="presentation"><SongRow song={q} simple play={() => player.jump(placeOf(q))} />{#if i}<button type="button" class="i k" aria-label="Take {q.title} out of the queue" onclick={() => player.remove(placeOf(q))}><Icon name="x" size={20} /></button><button type="button" class="i k grip" aria-label="Move {q.title}: drag, or use the arrow keys" onpointerdown={(e) => drag(e, q)} onkeydown={(e) => byKey(e, q)}><Icon name="drag" size={22} /></button>{/if}</div>{/each}{#if player.queue.length > player.index + 100}<li class="soft2" style="padding:12px 10px">and {many(player.queue.length - player.index - 100, 'more song')}</li>{/if}</ol>
      {/if}
    </section>
  </main>
</div>
{/if}

<style>
  .full { flex-direction: column; height: 100vh; height: 100dvh; min-height: 560px; overflow: hidden }
  .b { width: 48px; height: 48px }
  header { position: relative; display: grid; grid-template-columns: minmax(48px, 1fr) minmax(0, auto) minmax(48px, 1fr); align-items: center; gap: 12px; padding: 20px 32px 8px }
  .from { text-align: center; min-width: 0; font-size: 14px; line-height: 20px }
  .from p { color: #ddd }
  .from a { display: block; text-decoration: none; font-weight: 700; font-size: 15px }
  main { position: relative; flex: 1; min-height: 0; display: grid; grid-template-columns: minmax(0, 1fr) minmax(0, 1.15fr); gap: clamp(40px, 6vw, 88px); padding: 8px 72px 32px; width: 100%; max-width: 1480px; margin: 0 auto }
  .left { display: flex; flex-direction: column; gap: 18px; justify-content: center; min-height: 0; width: 100%; max-width: min(520px, calc(100vh - 380px)); min-width: 300px; margin-inline: auto }
  .art { width: 100% }
  h1 { font-size: 32px; line-height: 40px; font-weight: 900 }
  .by { display: block; font-size: 17px; line-height: 24px; color: #e2e2e2; text-decoration: none }
  .ends { display: flex; justify-content: space-between; font-size: 14px; font-variant-numeric: tabular-nums; margin-top: 4px }
  .keys { display: flex; align-items: center; justify-content: space-between }
  .right2 { display: flex; flex-direction: column; min-height: 0; gap: 16px; padding-top: 12px }
  .words { flex: 1; min-height: 0; overflow: auto; scrollbar-width: none; position: relative; padding: 24px 0 40vh; -webkit-mask-image: linear-gradient(transparent, #000 28px, #000 82%, transparent); mask-image: linear-gradient(transparent, #000 28px, #000 82%, transparent) }
  .words button, .words p { display: block; width: 100%; border: 0; background: none; text-align: start; padding: 10px 0; margin: 0; color: rgba(255,255,255,.66); font: 700 clamp(22px, 2.3vw, 32px)/1.35 Roboto, 'Nirmala UI', 'Noto Sans Devanagari', 'Noto Sans Gurmukhi', system-ui, sans-serif; cursor: pointer; transition: color .25s; overflow-wrap: anywhere }
  .words .gone { color: rgba(255,255,255,.5) }
  .words .now { color: #fff; font-size: clamp(26px, 2.8vw, 40px); font-weight: 900 }
  .words p { cursor: auto }
  .plain p { font-size: 20px; font-weight: 500; padding: 4px 0; color: #eee }
  .words .soft { font-size: 16px; font-weight: 400 }
  .words .note { display: flex; flex-wrap: wrap; align-items: center; gap: 10px; padding-bottom: 14px }
  .note .soft { font-size: 14px }
  .words .note :global(button) { display: inline-flex; width: auto; font: 500 14px Roboto, system-ui, sans-serif; color: #fff; padding: 0 16px; background: rgba(255,255,255,.14); cursor: pointer }
  .queue { flex: 1; min-height: 0; overflow: auto; margin: 0 }
  .line { display: flex; align-items: center }
  .line > :global(li) { flex: 1; min-width: 0 }
  .k { width: 44px; height: 44px }
  .grip { cursor: grab; touch-action: none }
  .held { background: rgba(255,255,255,.16); border-radius: 10px }
  .held .grip { cursor: grabbing }
  .soft2 { color: #ddd; font-size: 15px; line-height: 22px }
  .queue :global(.soft) { color: #ddd }
  .script { max-width: 420px }
  .was { display: block; font-size: .62em; font-weight: 500; line-height: 1.45; opacity: .92 }
  .ends2 { display: flex; align-items: center; justify-content: flex-end; gap: 4px }
  .there { align-self: center; max-width: 100%; height: 44px; font-size: 14px }
  @media (max-width: 1180px) { main { padding: 8px 28px 28px; gap: 40px } }
  @media (max-width: 760px) {
    .full { height: auto; min-height: 100dvh; padding-bottom: 0 }
    header { padding: 12px 12px 4px; grid-template-columns: 48px minmax(0, 1fr) auto; gap: 8px }
    .from p, .from a { white-space: nowrap; overflow: hidden; text-overflow: ellipsis }
    .ends2 { gap: 0 }
    main { display: flex; flex-direction: column; padding: 8px 22px 28px; gap: 28px }
    .left { max-width: 440px; min-width: 0 }
    h1 { font-size: 26px !important; line-height: 34px !important }
    .words { max-height: 62vh; min-height: 200px; padding-bottom: 20vh; flex: none }
    .queue { flex: none; overflow: visible }
  }
</style>
