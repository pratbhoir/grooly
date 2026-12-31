<script lang="ts">
  // The question before requests are deleted: it says what ends and what stays. Afterwards there is Undo.
  import { many, post, type Request } from '../api'
  import { asks, me, notes, trying } from '../state.svelte'
  import { deleting, isCancel } from '../requests'
  import Icon from './Icon.svelte'
  import Sheet from './Sheet.svelte'
  let { l, close, done }: { l: Request[]; close: () => void; done?: () => void } = $props()
  const one = $derived(l.length === 1 ? l[0] : null), cancel = $derived(isCancel(l, me.owner))
  let busy = $state(false)
  async function go() {
    busy = true
    const ids = l.map((r) => r.id), text = cancel ? 'Request cancelled' : one ? `“${one.name}” was deleted` : `${many(ids.length, 'request was', 'requests were')} deleted`
    if (await trying(() => post('/requests/delete', { ids }))) {
      const said = notes.say(text, { label: 'Undo', run: async () => { notes.drop(said); if (await trying(() => post('/requests/undelete', { ids }), 'Brought back')) asks.touch() } })
      asks.touch()
      close()
      done?.()
    }
    busy = false
  }
</script>

<Sheet title={cancel ? `Cancel “${one!.name}”?` : one ? `Delete “${one.name}”?` : `Delete ${many(l.length, 'request')}?`} {close}>
  <ul>{#each deleting(l, me.user?.name ?? '', me.owner) as x}<li><Icon name={x.stays ? 'check' : 'x'} size={22} /><span>{x.text}</span></li>{/each}</ul>
  <div class="row" style="gap:10px;justify-content:flex-end"><button type="button" class="p" disabled={busy} onclick={close}>Keep</button><button type="button" class="p danger" disabled={busy} onclick={go}>{cancel ? 'Cancel the request' : l.some((r) => r.state === 'approved') ? 'Stop and delete' : 'Delete'}</button></div>
</Sheet>

<style>
  ul { list-style: none; margin: 0; padding: 0; display: flex; flex-direction: column; gap: 14px }
  li { display: grid; grid-template-columns: 22px minmax(0, 1fr); gap: 12px; line-height: 22px; overflow-wrap: anywhere }
  .danger { background: #ffb4a8; color: #2a0c08 }
</style>
