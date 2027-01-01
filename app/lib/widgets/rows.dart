import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app.dart';
import '../core/models.dart';
import '../core/theme.dart';
import '../nav.dart';
import 'common.dart';
import 'cover.dart';
import 'download.dart';
import 'playlists.dart';
import 'track_menu.dart';

/// Three bars that move while the song plays.
class PlayingBars extends StatefulWidget {
  const PlayingBars({super.key, required this.moving});
  final bool moving;
  @override
  State<PlayingBars> createState() => _PlayingBarsState();
}

class _PlayingBarsState extends State<PlayingBars> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));

  void _sync() {
    if (widget.moving && !MediaQuery.disableAnimationsOf(context)) {
      if (!_c.isAnimating) _c.repeat();
    } else {
      _c.stop();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(PlayingBars old) {
    super.didUpdateWidget(old);
    _sync();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      RepaintBoundary(child: CustomPaint(size: const Size(17, 18), painter: _Bars(_c)));
}

class _Bars extends CustomPainter {
  _Bars(this.t) : super(repaint: t);
  final Animation<double> t;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = Shade.text;
    for (var i = 0; i < 3; i++) {
      final phase = (t.value + const [.55, .0, .3][i]) % 1;
      final h = size.height * (.35 + .65 * (1 - (2 * phase - 1).abs()));
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(i * 7.0, size.height - h, 3, h), const Radius.circular(1.5)),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_Bars old) => false;
}

/// One song in any list.
class TrackRow extends ConsumerWidget {
  const TrackRow(this.track, {super.key, required this.onTap, this.subtitle, this.number, this.trailing, this.onRemove, this.removeText = 'Remove from this playlist'});
  final Track track;

  /// Takes the song out of the list it is shown in, which [removeText] names.
  final VoidCallback? onRemove;
  final String removeText;
  final VoidCallback onTap;
  final String? subtitle;

  /// Shown in place of the cover on album pages.
  final int? number;
  final Widget? trailing;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ref.watch(nowProvider.select((n) => n.track?.id == track.id));
    final saved = ref.watch(downloadsProvider.select((d) => d.has(track.id)));
    final kept = !saved && ref.watch(shelfProvider.select((s) => s.has(track.id)));
    final away = !ref.watch(reachableProvider) && !saved && !kept && !track.onPhone && !ref.watch(aheadProvider.select((k) => k.containsKey(track.id)));
    final playing = current && ref.watch(playingProvider);

    final Widget lead;
    if (number != null) {
      lead = SizedBox(
        width: 28,
        child: Center(
          child: current ? PlayingBars(moving: playing) : Text(number! > 0 ? '$number' : '–', style: Type.second),
        ),
      );
    } else {
      lead = Stack(alignment: Alignment.center, children: [
        Cover(image: track.image, albumId: track.albumId, size: 54),
        if (current) ...[
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(color: Colors.black45, borderRadius: BorderRadius.circular(4)),
            ),
          ),
          PlayingBars(moving: playing),
        ],
      ]);
    }

    return Semantics(
      selected: current,
      child: Material(
        color: current ? const Color(0x1AFFFFFF) : Colors.transparent,
        child: InkWell(
          onTap: away ? () => say(context, 'This song isn\'t on your phone, and your server is out of reach') : onTap,
          onLongPress: () => showTrackMenu(context, track, onRemove: onRemove, removeText: removeText),
          child: Padding(
            padding: const EdgeInsets.only(left: gutter, right: 4),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: number == null ? 70 : 60),
              child: Row(children: [
                Opacity(opacity: away ? .45 : 1, child: lead),
                SizedBox(width: number == null ? 16 : 14),
                Expanded(
                  child: Opacity(
                    opacity: away ? .55 : 1,
                    child: _TwoLines(track.title, subtitle ?? track.artistLine, saved, kept),
                  ),
                ),
                trailing ??
                    IconButton(
                      onPressed: () => showTrackMenu(context, track, onRemove: onRemove, removeText: removeText),
                      tooltip: 'More options for ${track.title}',
                      icon: const Icon(Icons.more_vert_rounded, size: 21),
                    ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

class _TwoLines extends StatelessWidget {
  const _TwoLines(this.title, this.subtitle, this.saved, [this.kept = false]);
  final String title, subtitle;
  final bool saved, kept;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          spacing: 2,
          children: [
            Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: Type.title),
            Row(children: [
              if (saved) const SavedTick(),
              if (kept) const KeptMark(),
              Expanded(child: Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: Type.second)),
            ]),
          ],
        ),
      );
}

/// Albums, artists and folders in lists.
class ItemRow extends StatelessWidget {
  const ItemRow({
    super.key,
    required this.art,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.onLongPress,
    this.trailing,
    this.saved = false,
  });
  final Widget art;
  final String title, subtitle;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final Widget? trailing;
  final bool saved;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.only(left: gutter, right: 4),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 70),
            child: Row(children: [
              SizedBox(width: 54, child: Center(child: art)),
              const SizedBox(width: 16),
              Expanded(child: _TwoLines(title, subtitle, saved)),
              trailing ?? const SizedBox(width: 12),
            ]),
          ),
        ),
      );
}

/// A row for anything the server lists.
class ObjectRow extends ConsumerWidget {
  const ObjectRow(this.item, {super.key, this.onTrack});
  final Object item;
  final void Function(Track)? onTrack;

  @override
  Widget build(BuildContext context, WidgetRef ref) => switch (item) {
        final Track t => TrackRow(t, onTap: () => onTrack?.call(t)),
        final Album a => ItemRow(
            art: Cover(image: a.image, albumId: a.id, size: 54),
            title: a.title,
            subtitle: 'Album, ${a.artistLine}',
            saved: ref.watch(downloadsProvider.select((d) => d.groups.containsKey('album:${a.id}'))),
            onTap: () => openAlbum(context, a.id),
          ),
        final Artist a => ItemRow(
            art: ArtistPhoto(image: a.image, name: a.name, id: a.id),
            title: a.name,
            subtitle: a.trackCount > 0 ? 'Artist, ${plural(a.trackCount, 'song')}' : 'Artist',
            onTap: () => openArtist(context, a.id),
          ),
        final Folder f => FolderRow(f),
        final Playlist p => PlaylistRow(p),
        _ => const SizedBox.shrink(),
      };
}

/// The mark of the favourites list.
class HeartArt extends StatelessWidget {
  const HeartArt({super.key});
  @override
  Widget build(BuildContext context) => Container(
        width: 54,
        height: 54,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(4),
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFFB4506E), Color(0xFF4A2A6B)],
          ),
        ),
        child: const Icon(Icons.favorite_rounded, size: 26),
      );
}

class FolderArt extends StatelessWidget {
  const FolderArt({super.key, this.size = 54});
  final double size;
  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(color: Shade.raised, borderRadius: BorderRadius.circular(8)),
        child: Icon(Icons.folder_rounded, size: size * .48, color: const Color(0xFFD8D8D8)),
      );
}

class AlbumCard extends StatelessWidget {
  const AlbumCard(this.album, {super.key, this.width = 164, this.subtitle});
  final Album album;
  final double width;
  final String? subtitle;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: width,
        child: InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: () => openAlbum(context, album.id),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 2, children: [
            Cover(image: album.image, albumId: album.id, size: width, radius: 6),
            const SizedBox(height: 6),
            Text(album.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: Type.title),
            Text(subtitle ?? album.artistLine, maxLines: 1, overflow: TextOverflow.ellipsis, style: Type.second),
          ]),
        ),
      );
}

class ArtistCard extends StatelessWidget {
  const ArtistCard(this.artist, {super.key});
  final Artist artist;
  @override
  Widget build(BuildContext context) => SizedBox(
        width: 112,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => openArtist(context, artist.id),
          child: Column(children: [
            ArtistPhoto(image: artist.image, name: artist.name, id: artist.id, size: 112),
            const SizedBox(height: 8),
            Text(artist.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: Type.title),
          ]),
        ),
      );
}
