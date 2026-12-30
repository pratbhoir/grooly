// A cover found with a match: whether a song has one already, and giving it the suggested one.
import { get, post, put, type Details, type Song } from './api'
import { changed, trying } from './state.svelte'

export const hasCover = (song: string) => get<Details>(`/songs/${song}/details`).then((d) => !!d.cover).catch(() => true)

// The album may have changed with the details just taken, so the song is asked where it is now.
export async function giveCover(song: string, group: string) {
  await trying(async () => {
    const [s] = await post<Song[]>('/songs/these', { ids: [song] })
    if (!s) return
    await put(`/albums/${s.albumId}/cover?from=${group}`)
    changed(s.albumId)
  })
}
