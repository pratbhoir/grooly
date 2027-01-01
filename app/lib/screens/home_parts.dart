/// The parts of the home page that depend on what the listener has played.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app.dart';
import '../core/answers.dart';
import '../core/home.dart';
import '../core/models.dart';
import '../core/theme.dart';
import '../nav.dart';
import '../player/history.dart';
import '../player/player.dart';
import '../widgets/bars.dart';
import '../widgets/common.dart';
import '../widgets/cover.dart';
import 'pick_artists.dart';

const _all = PlaySource('', 'library', 'All songs');
const _favourites = PlaySource('favourites', 'favourites', 'Favourites');

bool _large(BuildContext context) => MediaQuery.textScalerOf(context).scale(1) > 1.3;

/// Plays songs the server picks by chance.
Future<void> playMixed(BuildContext context, WidgetRef ref, {bool liked = false}) async {
  final app = ref.read(appProvider);
  try {
    final tracks = await app.api.anySongs(liked: liked);
    if (tracks.isEmpty) {
      if (context.mounted) say(context, 'There is nothing to play here yet');
      return;
    }
    await app.player.playAll(tracks, liked ? _favourites : _all, shuffle: true);
  } on Exception catch (e) {
    if (context.mounted) say(context, '$e');
  }
}

Future<void> chooseArtists(BuildContext context, WidgetRef ref) async {
  final app = ref.read(appProvider);
  final done = await Navigator.of(context, rootNavigator: true).push(
    MaterialPageRoute<PickedArtists>(fullscreenDialog: true, builder: (_) => const PickArtistsScreen()),
  );
  if (done == null || !context.mounted) return;
  say(
    context,
    done.count == 0 ? 'Saved. No artists chosen.' : 'Saved. ${plural(done.count, 'artist')} in your favourites.',
    seconds: 6,
    action: 'Undo',
    onAction: () async {
      try {
        await app.likeArtists(done.off, done.on);
      } on Exception catch (e) {
        if (context.mounted) say(context, '$e');
      }
    },
  );
}

/// "today", "on Monday" or "on 14 August".
String lastPlayed(DateTime at, DateTime now) {
  final d = dayName(at, now);
  return d == 'Today' || d == 'Yesterday' ? 'Last played ${d.toLowerCase()}' : 'Last played on $d';
}

/// The song played last, when nothing is waiting in the player.
class LastSong extends ConsumerWidget {
  const LastSong(this.track, this.at, {super.key});
  final Track track;
  final DateTime at;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final app = ref.watch(appProvider);
    final fav = ref.watch(favoritesProvider)[track.id] ?? track.favorite;
    return Padding(
      padding: const EdgeInsets.fromLTRB(gutter, 14, gutter, 0),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Semantics(
            button: true,
            label: 'Open the album ${track.album}',
            child: InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () => openAlbum(context, track.albumId),
              child: Cover(image: track.image, albumId: track.albumId, size: 112, radius: 10),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(lastPlayed(at, DateTime.now()), style: Type.second.copyWith(color: const Color(0xFFD0D0D0))),
              const SizedBox(height: 2),
              Text(track.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 24, height: 28 / 24, fontWeight: FontWeight.w800)),
              const SizedBox(height: 4),
              Text(track.artistLine, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, height: 20 / 15)),
            ]),
          ),
        ]),
        const SizedBox(height: 14),
        Row(children: [
          Expanded(
            child: FilledButton.icon(
              onPressed: () => app.player.playAll([track], PlaySource.none),
              icon: const Icon(Icons.play_arrow_rounded),
              label: const Text('Play again'),
            ),
          ),
          const SizedBox(width: 8),
          IconButton(
            onPressed: () async {
              try {
                await app.setFavorite('track', track.id, !fav);
              } on Exception catch (e) {
                if (context.mounted) say(context, '$e');
              }
            },
            tooltip: fav ? 'Remove from favourites' : 'Add to favourites',
            icon: Icon(fav ? Icons.favorite_rounded : Icons.favorite_border_rounded),
          ),
        ]),
      ]),
    );
  }
}

/// Favourites and the whole library, each started with one tap.
class QuickPlay extends ConsumerWidget {
  const QuickPlay(this.home, {super.key});
  final HomeInfo home;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final n = home.favourites;
    final tiles = [
      if (n > 0)
        _Quick(
          icon: Icons.favorite_rounded,
          color: const Color(0xFF8F1D3F),
          title: 'Favourites',
          text: '${plural(n, 'song')}${n > 1 ? ', mixed' : ''}',
          onTap: () => playMixed(context, ref, liked: true),
        ),
      _Quick(
        icon: Icons.shuffle_rounded,
        color: const Color(0xFF33297D),
        title: 'Shuffle all',
        text: plural(home.songs, 'song'),
        onTap: () => playMixed(context, ref),
      ),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(gutter, 14, gutter, 0),
      child: _large(context)
          ? Column(spacing: 8, children: tiles)
          : IntrinsicHeight(
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 8, children: [for (final t in tiles) Expanded(child: t)]),
            ),
    );
  }
}

class _Quick extends StatelessWidget {
  const _Quick({required this.icon, required this.color, required this.title, required this.text, required this.onTap});
  final IconData icon;
  final Color color;
  final String title, text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: 'Play $title, $text',
        excludeSemantics: true,
        child: Material(
          color: const Color(0x1FFFFFFF),
          borderRadius: BorderRadius.circular(14),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Row(children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(10)),
                  child: Icon(icon, size: 24),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: Type.title),
                    Text(text, maxLines: 2, overflow: TextOverflow.ellipsis, style: Type.second.copyWith(fontSize: 13, height: 17 / 13, color: const Color(0xFFD0D0D0))),
                  ]),
                ),
              ]),
            ),
          ),
        ),
      );
}

/// The first thing a new listener sees.
class Welcome extends ConsumerWidget {
  const Welcome(this.home, this.stage, this.covers, {super.key});
  final HomeInfo home;
  final Stage stage;
  final List<String> covers;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Container(
        margin: const EdgeInsets.fromLTRB(gutter, 14, gutter, 0),
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 16),
        decoration: BoxDecoration(color: const Color(0xFF201536), borderRadius: BorderRadius.circular(20)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          BarsWall(covers),
          const SizedBox(height: 18),
          Semantics(
            header: true,
            child: Text('${plural(home.songs, 'song')}, ready to play',
                style: const TextStyle(fontSize: 28, height: 32 / 28, fontWeight: FontWeight.w900, letterSpacing: -.4)),
          ),
          const SizedBox(height: 8),
          Text(
            switch (stage) {
              Stage.guest => 'Pick something below, or let Grooly choose.',
              Stage.off => 'You asked Grooly not to keep what you play, so this page stays the same.',
              _ => 'Play some music, and this page starts to follow your taste.',
            },
            style: const TextStyle(fontSize: 16, height: 23 / 16, color: Color(0xFFE2DBF0)),
          ),
          const SizedBox(height: 18),
          FilledButton.icon(
            onPressed: () => playMixed(context, ref),
            icon: const Icon(Icons.shuffle_rounded),
            label: const Text('Shuffle all'),
          ),
          if (stage != Stage.guest) ...[
            const SizedBox(height: 10),
            FilledButton.icon(
              onPressed: () => chooseArtists(context, ref),
              style: FilledButton.styleFrom(backgroundColor: const Color(0x29FFFFFF), foregroundColor: Shade.text),
              icon: const Icon(Icons.favorite_border_rounded),
              label: Text(home.artists == 0 ? 'Choose artists you like' : 'Change artists (${home.artists})', textAlign: TextAlign.center),
            ),
          ],
        ]),
      );
}

/// How far the listener's own mixes are.
class Growing extends StatelessWidget {
  const Growing(this.home, {super.key});
  final HomeInfo home;

  @override
  Widget build(BuildContext context) {
    Widget bar(String name, int n, int need) {
      final v = n.clamp(0, need);
      return Semantics(
        label: '$name, $v of $need',
        excludeSemantics: true,
        child: Column(children: [
          Row(children: [
            Expanded(child: Text(name, style: Type.title)),
            Text('$v of $need', style: Type.title.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
          ]),
          const SizedBox(height: 6),
          LinearProgressIndicator(
            value: v / need,
            minHeight: 6,
            borderRadius: BorderRadius.circular(3),
            backgroundColor: const Color(0x33FFFFFF),
          ),
        ]),
      );
    }

    return Container(
      margin: const EdgeInsets.fromLTRB(gutter, 18, gutter, 0),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: Shade.bar, borderRadius: BorderRadius.circular(16)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Semantics(
          header: true,
          child: Text(home.soon ? 'Ready. Your mixes can start tomorrow.' : 'Your own mixes are on the way',
              style: const TextStyle(fontSize: 18, height: 24 / 18, fontWeight: FontWeight.w700)),
        ),
        const SizedBox(height: 4),
        Text(
          home.soon
              ? 'Grooly makes them overnight from what you play.'
              : 'The first one appears here after about ${home.needPlays} plays from ${home.needArtists} artists.',
          style: Type.second,
        ),
        const SizedBox(height: 14),
        bar('Plays', home.plays, home.needPlays),
        const SizedBox(height: 12),
        bar('Artists', home.by, home.needArtists),
      ]),
    );
  }
}

/// Things worth doing first. Each can be put away, on all devices at once.
class StartCards extends ConsumerWidget {
  const StartCards(this.home, this.cards, {super.key});
  final HomeInfo home;
  final List<String> cards;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final owner = ref.watch(adminProvider).value ?? false;
    final rest = 'The rest becomes a request${owner ? '' : ', which the owner can see'}.';
    return Padding(
      padding: const EdgeInsets.fromLTRB(gutter, 20, gutter, 0),
      child: Column(spacing: 12, children: [
        for (final key in cards)
          if (key == 'pick')
            _Card(
              key: const ValueKey('pick'),
              icon: Icons.favorite_border_rounded,
              color: const Color(0xFF4A1836),
              title: 'Choose artists you like',
              text: 'They become your favourites, and Grooly makes a first list from them.',
              button: 'Choose artists',
              onTap: () => chooseArtists(context, ref),
              onClose: () => _close(context, ref, key, 'Closed. You can still press the heart on an artist\'s page.'),
            )
          else
            _Card(
              key: const ValueKey('bring'),
              icon: home.links ? Icons.link_rounded : Icons.playlist_add_rounded,
              color: const Color(0xFF0F3D4A),
              title: home.links ? 'Bring a playlist' : 'Bring a list of songs',
              text: home.links
                  ? 'Paste a link from Spotify or YouTube Music. Songs that are here play at once. $rest'
                  : 'Paste the names of songs. The ones that are here play at once. $rest',
              button: home.links ? 'Paste a link' : 'Paste a list',
              onTap: () => openPage(context, 'requests'),
              onClose: () => _close(context, ref, key, 'Closed. You find it in Library, under Requests.'),
            ),
      ]),
    );
  }

  Future<void> _close(BuildContext context, WidgetRef ref, String key, String words) async {
    final app = ref.read(appProvider);
    // The card is gone by the time somebody presses Undo, so nothing here may lean on it.
    final box = ProviderScope.containerOf(context, listen: false), bar = ScaffoldMessenger.of(context);
    Future<bool> set(bool closed) async {
      try {
        await app.api.closeCard(key, closed);
        box.invalidate(homeInfoProvider);
        return true;
      } on Exception catch (e) {
        bar
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text('$e')));
        return false;
      }
    }

    if (!await set(true)) return;
    bar
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(words),
        duration: const Duration(seconds: 6),
        persist: false,
        action: SnackBarAction(label: 'Undo', onPressed: () => set(false)),
      ));
  }
}

class _Card extends StatelessWidget {
  const _Card({
    super.key,
    required this.icon,
    required this.color,
    required this.title,
    required this.text,
    required this.button,
    required this.onTap,
    required this.onClose,
  });
  final IconData icon;
  final Color color;
  final String title, text, button;
  final VoidCallback onTap, onClose;

  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(18)),
        padding: const EdgeInsets.fromLTRB(16, 4, 4, 16),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(color: const Color(0x24FFFFFF), borderRadius: BorderRadius.circular(12)),
              child: Icon(icon, size: 26),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Semantics(
                  header: true,
                  child: Text(title, style: const TextStyle(fontSize: 17, height: 23 / 17, fontWeight: FontWeight.w700)),
                ),
                const SizedBox(height: 2),
                Text(text, style: Type.second.copyWith(color: const Color(0xFFE6E6E6))),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: onTap,
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0x29FFFFFF),
                    foregroundColor: Shade.text,
                    minimumSize: const Size(64, 46),
                    textStyle: const TextStyle(fontFamily: 'Roboto', fontSize: 15, fontWeight: FontWeight.w600),
                  ),
                  child: Text(button),
                ),
              ]),
            ),
          ),
          IconButton(onPressed: onClose, tooltip: 'Close: $title', icon: const Icon(Icons.close_rounded, size: 21)),
        ]),
      );
}

/// What was played last, small and side by side, so that going back takes a single tap.
class RecentGrid extends ConsumerWidget {
  const RecentGrid(this.items, {super.key});
  final List<Object> items;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    const size = 13.0, line = 17.0;
    final scaled = MediaQuery.textScalerOf(context).scale(size) / size;
    // Two lines of the name always fit, however large the system makes text.
    final height = (line * 2 * scaled + 12).clamp(56.0, 96.0);

    Widget tile(double width, Object item) {
      final (Widget art, String name, String kind, VoidCallback open) = switch (item) {
        final Album a => (Cover(image: a.image, albumId: a.id, size: height, radius: 0), a.title, 'Album', () => openAlbum(context, a.id)),
        final Artist a => (
            Padding(padding: const EdgeInsets.all(5), child: ArtistPhoto(image: a.image, name: a.name, id: a.id, size: height - 10)),
            a.name,
            'Artist',
            () => openArtist(context, a.id),
          ),
        final Playlist p => (
            artOf(p, size: height, radius: 0),
            p.name,
            p.id.startsWith(autoMark) ? 'Made by Grooly' : 'Playlist',
            () => openPlaylist(context, p.id),
          ),
        final Track t => (
            Stack(alignment: Alignment.center, children: [
              Cover(image: t.image, albumId: t.albumId, size: height, radius: 0),
              Positioned.fill(child: ColoredBox(color: Colors.black.withValues(alpha: .35))),
              const Icon(Icons.play_arrow_rounded, size: 28),
            ]),
            t.title,
            'Play the song',
            () => ref.read(appProvider).player.playAll([t], PlaySource.none),
          ),
        _ => (const SizedBox.shrink(), '', '', () {}),
      };
      return SizedBox(
        width: width,
        height: height,
        child: Semantics(
          button: true,
          label: '$name, $kind',
          excludeSemantics: true,
          child: Material(
            color: Shade.bar,
            borderRadius: BorderRadius.circular(8),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: open,
              child: Row(children: [
                art,
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: Text(name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: size, height: line / size, fontWeight: FontWeight.w500)),
                  ),
                ),
              ]),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: gutter),
      child: LayoutBuilder(builder: (context, c) {
        final columns = scaled > 1.3 ? 1 : 2;
        final width = (c.maxWidth - 8 * (columns - 1)) / columns;
        return Wrap(spacing: 8, runSpacing: 8, children: [for (final i in items) tile(width, i)]);
      }),
    );
  }
}
