import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:audio_service/audio_service.dart' show AudioService;
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';

import '../core/app.dart';
import '../core/models.dart';
import '../core/theme.dart';
import '../core/tint.dart';

/// The server answers a request for a missing cover with a stand-in picture and
/// "no-store". Treating that as an error lets the app draw its own cover.
class _RealCoversOnly extends FileService {
  final _client = http.Client();

  @override
  Future<FileServiceResponse> get(String url, {Map<String, String>? headers}) async {
    final request = http.Request('GET', Uri.parse(url))..headers.addAll(headers ?? const {});
    final r = await _client.send(request).timeout(const Duration(seconds: 20));
    if ((r.headers['cache-control'] ?? '').contains('no-store')) {
      unawaited(r.stream.drain<void>().catchError((Object _) {}));
      throw HttpExceptionWithStatus(404, 'No cover', uri: request.url);
    }
    return _CoverResponse(r, request.url);
  }
}

/// Covers rarely change, so one is checked again only after a week.
class _CoverResponse extends HttpGetResponse {
  _CoverResponse(super.response, super.uri);
  final _until = DateTime.now().add(const Duration(days: 7));
  @override
  DateTime get validTill => _until;
}

/// Replaced in tests.
CacheManager coverCache = CacheManager(Config('covers', maxNrOfCacheObjects: 3000, fileService: _RealCoversOnly()));

/// A song or album cover, always square.
class Cover extends ConsumerWidget {
  const Cover({super.key, required this.image, required this.albumId, this.size, this.radius = 4});
  final String image, albumId;

  /// Null fills the available width.
  final double? size;
  final double radius;

  static String serverSize(double px) => px <= 96 ? 'small' : px <= 256 ? 'medium' : 'large';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final app = ref.watch(appProvider);
    // Counts up when the cover is changed, so an old picture under the same name goes.
    final turn = ValueKey(ref.watch(coverTurnsProvider.select((t) => t[albumId])));
    final box = LayoutBuilder(builder: (context, c) {
      final px = (size ?? c.maxWidth) * MediaQuery.devicePixelRatioOf(context);
      if (image.startsWith(phoneMark)) {
        return _PhoneCover(image, px.round(), DrawnCover(albumId));
      }
      final local = app.downloads.coverFor(albumId);
      final url = app.api.coverUrl(image, serverSize(px));
      final drawn = DrawnCover(albumId);
      if (local != null) {
        return Image.file(local, key: turn, fit: BoxFit.cover, cacheWidth: px.round(), gaplessPlayback: true, errorBuilder: (_, _, _) => drawn);
      }
      if (url == null) return drawn;
      return CachedNetworkImage(
        key: turn,
        imageUrl: url,
        httpHeaders: app.api.pictureHeaders,
        cacheManager: coverCache,
        fit: BoxFit.cover,
        fadeInDuration: const Duration(milliseconds: 180),
        fadeOutDuration: Duration.zero,
        placeholder: (_, _) => const ColoredBox(color: Shade.bar),
        errorWidget: (_, _, _) => drawn,
      );
    });
    return ExcludeSemantics(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: SizedBox(width: size, height: size, child: size == null ? AspectRatio(aspectRatio: 1, child: box) : box),
      ),
    );
  }
}

final _phoneCoverProvider = FutureProvider.family<File?, String>((ref, image) => ref.watch(appProvider).phone.cover(image));

/// The picture inside a music file on the phone.
class _PhoneCover extends ConsumerWidget {
  const _PhoneCover(this.image, this.px, this.drawn);
  final String image;
  final int px;
  final Widget drawn;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    var file = ref.watch(appProvider).phone.coverFor(image);
    if (file == null) {
      final read = ref.watch(_phoneCoverProvider(image));
      if (read.isLoading) return const ColoredBox(color: Shade.bar);
      file = read.value;
    }
    if (file == null) return drawn;
    return Image.file(file, fit: BoxFit.cover, cacheWidth: px, gaplessPlayback: true, errorBuilder: (_, _, _) => drawn);
  }
}

BoxDecoration _drawn(double hue, double end) => BoxDecoration(
      gradient: LinearGradient(
        begin: const Alignment(-.5, -.87),
        end: const Alignment(.5, .87),
        colors: [HSLColor.fromAHSL(1, hue, .26, .27).toColor(), HSLColor.fromAHSL(1, hue, .30, end).toColor()],
      ),
    );

/// Stands in for a missing cover: sound bars, in a colour that belongs to the
/// album. The web client draws the same one.
class DrawnCover extends StatelessWidget {
  const DrawnCover(this.album, {super.key});
  final String album;

  @override
  Widget build(BuildContext context) {
    final hue = hueOf(album);
    return DecoratedBox(
      decoration: _drawn(hue, .11),
      child: SizedBox.expand(child: CustomPaint(painter: _Bars(HSLColor.fromAHSL(1, hue, .24, .62).toColor()))),
    );
  }
}

class _Bars extends CustomPainter {
  const _Bars(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final unit = size.shortestSide * .38 / 24;
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2.6 * unit
      ..strokeCap = StrokeCap.round;
    final c = size.center(Offset.zero);
    for (final (x, top, end) in const [(6.0, 10.0, 14.0), (10.0, 7.0, 17.0), (14.0, 4.5, 19.5), (18.0, 9.0, 15.0)]) {
      canvas.drawLine(c + Offset(x - 12, top - 12) * unit, c + Offset(x - 12, end - 12) * unit, paint);
    }
  }

  @override
  bool shouldRepaint(_Bars old) => old.color != color;
}

/// The first letters of up to two words of a name, without "The".
String initials(String name) => [
      for (final w in name.replaceFirst(RegExp('^the ', caseSensitive: false), '').split(RegExp(r'[\s-]+')))
        ?RegExp(r'[\p{L}\p{N}]\p{M}*', unicode: true).stringMatch(w),
    ].take(2).join().toUpperCase();

/// Stands in for a missing picture of an artist. [id] gives the colour, as on
/// the web; the name does where there is none.
class DrawnFace extends StatelessWidget {
  const DrawnFace(this.name, {super.key, this.id = ''});
  final String name, id;

  @override
  Widget build(BuildContext context) {
    final hue = hueOf(id.isEmpty ? name : id), text = initials(name);
    return DecoratedBox(
      decoration: _drawn(hue, .13),
      child: Center(
        child: FractionallySizedBox(
          widthFactor: .56,
          heightFactor: .4,
          child: FittedBox(
            child: Text(
              text.isEmpty ? '?' : text,
              textScaler: TextScaler.noScaling,
              style: TextStyle(color: HSLColor.fromAHSL(1, hue, .30, .76).toColor(), fontWeight: FontWeight.w700),
            ),
          ),
        ),
      ),
    );
  }
}

class ArtistPhoto extends ConsumerWidget {
  const ArtistPhoto({super.key, required this.image, required this.name, this.id = '', this.size = 54});
  final String image, name, id;
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final url = ref.watch(appProvider).api.artistUrl(image);
    final drawn = DrawnFace(name, id: id);
    return ExcludeSemantics(
      child: ClipOval(
        child: SizedBox.square(
          dimension: size,
          child: url == null
              ? drawn
              : CachedNetworkImage(
                  imageUrl: url,
                  httpHeaders: ref.watch(appProvider).api.pictureHeaders,
                  cacheManager: coverCache,
                  fit: BoxFit.cover,
                  placeholder: (_, _) => const ColoredBox(color: Shade.bar),
                  errorWidget: (_, _, _) => drawn,
                ),
        ),
      ),
    );
  }
}

/// Drops what the phone kept under an address.
Future<void> forgetCover(String url) async {
  for (final cache in [() => coverCache, () => AudioService.cacheManager]) {
    try {
      await cache().removeFile(url);
    } on Object {
      // It was not there.
    }
  }
  PaintingBinding.instance.imageCache
    ..clear()
    ..clearLiveImages();
}

/// A cover that was found online but not chosen yet. [onGone] is told when there is none.
class FoundCover extends ConsumerWidget {
  const FoundCover(this.id, {super.key, this.size, this.radius = 6, this.onGone});
  final String id;
  final double? size;
  final double radius;
  final VoidCallback? onGone;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final api = ref.watch(appProvider).api;
    final Widget picture = CachedNetworkImage(
      imageUrl: api.foundCover(id) ?? '',
      httpHeaders: api.pictureHeaders,
      cacheManager: coverCache,
      fit: BoxFit.cover,
      placeholder: (_, _) => const ColoredBox(color: Shade.raised),
      errorWidget: (_, _, _) {
        if (onGone case final f?) WidgetsBinding.instance.addPostFrameCallback((_) => f());
        return const ColoredBox(color: Shade.raised);
      },
    );
    return ExcludeSemantics(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: SizedBox(width: size, height: size, child: AspectRatio(aspectRatio: 1, child: picture)),
      ),
    );
  }
}

/// The picture of something a pasted link leads to.
class LinkCover extends ConsumerWidget {
  const LinkCover(this.picture, {super.key, required this.title, required this.size, this.round = false});
  final String picture, title;
  final double size;
  final bool round;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final api = ref.watch(appProvider).api;
    final url = api.linkPicture(picture);
    final Widget drawn = round ? DrawnFace(title) : DrawnCover(picture);
    return ExcludeSemantics(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(round ? size / 2 : 6),
        child: SizedBox.square(
          dimension: size,
          child: url == null
              ? drawn
              : CachedNetworkImage(
                  imageUrl: url,
                  httpHeaders: api.pictureHeaders,
                  cacheManager: coverCache,
                  fit: BoxFit.cover,
                  fadeInDuration: const Duration(milliseconds: 180),
                  fadeOutDuration: Duration.zero,
                  placeholder: (_, _) => const ColoredBox(color: Shade.bar),
                  errorWidget: (_, _, _) => drawn,
                ),
        ),
      ),
    );
  }
}

/// Colours are worked out once per cover and kept while the app is open.
final tintProvider = FutureProvider.family<Tint, (String albumId, String image)>((ref, key) async {
  final app = ref.watch(appProvider);
  ref.watch(coverTurnsProvider.select((t) => t[key.$1]));
  final own = key.$2.startsWith(phoneMark), none = tintFor(key.$1);
  File? file = own ? await app.phone.cover(key.$2) : app.downloads.coverFor(key.$1);
  if (own && file == null) return none;
  if (file == null) {
    final url = app.api.coverUrl(key.$2, 'medium');
    if (url == null) return none;
    try {
      file = await coverCache.getSingleFile(url, headers: app.api.pictureHeaders);
    } on Exception {
      return none;
    }
  }
  try {
    final codec = await ui.instantiateImageCodec(await file.readAsBytes(), targetWidth: 48, targetHeight: 48);
    final frame = await codec.getNextFrame();
    final tint = await tintOf(frame.image);
    frame.image.dispose();
    codec.dispose();
    return tint;
  } on Exception {
    return none;
  }
});

/// Paints the artwork fade behind [child] and cross-fades between songs.
class TintedPage extends ConsumerStatefulWidget {
  const TintedPage({super.key, required this.albumId, required this.image, required this.child, this.end = Shade.page, this.reach = .62});
  final String albumId, image;
  final Widget child;
  final Color end;
  final double reach;

  @override
  ConsumerState<TintedPage> createState() => _TintedPageState();
}

class _TintedPageState extends ConsumerState<TintedPage> {
  Tint _last = Tint.neutral;

  @override
  Widget build(BuildContext context) {
    // The old colours stay until the new ones are ready, so the page never flashes grey.
    _last = ref.watch(tintProvider((widget.albumId, widget.image))).value ?? _last;
    return AnimatedContainer(
      duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 400),
      curve: Curves.easeOut,
      decoration: Fade(_last, end: widget.end, reach: widget.reach),
      child: widget.child,
    );
  }
}
