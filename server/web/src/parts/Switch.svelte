<script lang="ts">
  let { title, sub, on, set }: { title: string; sub: string; on: boolean; set: (v: boolean) => void } = $props()
  const id = $props.id()
</script>

<div class="set"><label for={id} style="flex:1;cursor:pointer"><span style="display:block;font-size:16px;line-height:22px;font-weight:500">{title}</span><span class="small soft">{sub}</span></label><input {id} type="checkbox" class="sw" role="switch" checked={on} onchange={(e) => set(e.currentTarget.checked)}></div>
