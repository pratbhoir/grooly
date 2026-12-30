import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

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
  const Cover({super.key, required this.image, required this.albumId, required this.title, this.size, this.radius = 4});
  final String image, albumId, title;

  /// Null fills the available width.
  final double? size;
  final double radius;

  static String serverSize(double px) => px <= 96 ? 'small' : px <= 256 ? 'medium' : 'large';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final app = ref.watch(appProvider);
    final box = LayoutBuilder(builder: (context, c) {
      final px = (size ?? c.maxWidth) * MediaQuery.devicePixelRatioOf(context);
      if (image.startsWith(phoneMark)) {
        return _PhoneCover(image, px.round(), DrawnCover(seed: albumId, title: title));
      }
      final local = app.downloads.coverFor(albumId);
      final url = app.api.coverUrl(image, serverSize(px));
      final drawn = DrawnCover(seed: albumId, title: title);
      if (local != null) {
        return Image.file(local, fit: BoxFit.cover, cacheWidth: px.round(), gaplessPlayback: true, errorBuilder: (_, _, _) => drawn);
      }
      if (url == null) return drawn;
      return CachedNetworkImage(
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

/// Stands in for a missing cover. The same album always gets the same one.
class DrawnCover extends StatelessWidget {
  const DrawnCover({super.key, required this.seed, required this.title});
  final String seed, title;

  @override
  Widget build(BuildContext context) {
    final n = seed.codeUnits.fold(7, (a, c) => (a * 31 + c) & 0x3fffffff);
    final hue = (n % 360).toDouble();
    final letter = title.trim().isEmpty ? '' : title.trim().characters.first.toUpperCase();
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            HSLColor.fromAHSL(1, hue, .22, .34).toColor(),
            HSLColor.fromAHSL(1, (hue + 40) % 360, .28, .16).toColor(),
          ],
        ),
      ),
      child: FractionallySizedBox(
        widthFactor: .44,
        heightFactor: .44,
        child: FittedBox(
          child: Text(letter, style: const TextStyle(color: Color(0xCCFFFFFF), fontWeight: FontWeight.w700)),
        ),
      ),
    );
  }
}

class ArtistPhoto extends ConsumerWidget {
  const ArtistPhoto({super.key, required this.image, required this.name, this.size = 54});
  final String image, name;
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final url = ref.watch(appProvider).api.artistUrl(image);
    final drawn = DrawnCover(seed: name, title: name);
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
    final drawn = DrawnCover(seed: title, title: title);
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
  final own = key.$2.startsWith(phoneMark);
  File? file = own ? await app.phone.cover(key.$2) : app.downloads.coverFor(key.$1);
  if (own && file == null) return Tint.neutral;
  if (file == null) {
    final url = app.api.coverUrl(key.$2, 'medium');
    if (url == null) return Tint.neutral;
    try {
      file = await coverCache.getSingleFile(url, headers: app.api.pictureHeaders);
    } on Exception {
      return Tint.neutral;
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
    return Tint.neutral;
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
