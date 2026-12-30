<script lang="ts">
  // Shown only for lyrics in another script: English letters, as written, or both.
  import { prefs } from '../state.svelte'
  import Choose from './Choose.svelte'
</script>

<Choose label="Letters of the lyrics" items={[['letters', 'English letters'], ['original', 'Original'], ['both', 'Both']]} value={prefs.script} pick={(script) => prefs.set({ script })} />
