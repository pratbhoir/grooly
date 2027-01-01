import 'dart:io';

import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app.dart';
import '../core/models.dart';
import '../core/tint.dart';
import '../widgets/bars.dart';
import '../widgets/cover.dart';

/// How a picture comes about: a file, or what to draw. Read by CarArt.kt.
typedef Plan = Map<String, Object?>;

/// Names pictures for Android Auto, and finds them once it asks. Android Auto reads no addresses
/// of a server, and nothing here tells it the address or the sign-in.
class CarPictures {
  CarPictures(this._app);
  final App _app;

  static const _package = 'app.grooly.mobile', _most = 6000;
  final _plans = <String, Future<Plan?> Function()>{};

  static Uri icon(String name) => Uri.parse('android.resource://$_package/drawable/ic_car_$name');

  Uri _named(String what, Future<Plan?> Function() plan) {
    final s = _app.session.value;
    final key = _key('${s?.base}|$what');
    // Asked for lately means kept longest.
    _plans
      ..remove(key)
      ..[key] = plan;
    if (_plans.length > _most) _plans.remove(_plans.keys.first);
    return Uri(scheme: 'content', host: '$_package.art', path: '/$key');
  }

  static String _key(String s) {
    String half(int h) {
      for (final c in s.codeUnits) {
        h = ((h ^ c) * 0x01000193) & 0xffffffff;
      }
      return h.toRadixString(16).padLeft(8, '0');
    }

    return half(0x811c9dc5) + half(0x1b873593);
  }

  /// The answer to Android's question. Null when the picture cannot be had now.
  Future<Plan?> plan(String key) async => _plans[key]?.call();

  int _turn(String album) => _app.api.coverTurns.value[album] ?? 0;

  Uri song(Track t) => t.onPhone
      ? _named('phone|${t.image}', () async {
          final f = await _app.phone.cover(t.image);
          return f == null ? _bars(t.albumId) : {'file': f.path};
        })
      : album(t.albumId, t.image);

  Uri album(String id, String image) => _named('album|$id|$image|${_turn(id)}', () async {
        final c = await _cover(id, image);
        return c.file != null ? {'file': c.file!.path} : c.none ? _bars(id) : null;
      });

  Uri artist(Artist a) => _named('artist|${a.id}|${a.image}', () async {
        final url = _app.api.artistUrl(a.image);
        final c = url == null ? (file: null, none: true) : await _fetch(url);
        return c.file != null ? {'file': c.file!.path} : c.none ? _letters(a) : null;
      });

  Uri list(Playlist p) {
    final covers = p.images;
    if (p.color == null && covers.isNotEmpty && covers.length < 4) return album(covers.first, covers.first);
    return _named('list|${p.id}|${p.color}|${[for (final c in covers) '$c.${_turn(c)}'].join(',')}', () async {
      if (p.color == null && covers.isEmpty) return _bars('');
      final found = await Future.wait([for (final c in covers.take(4)) _cover(c, c)]);
      // Waits for a better moment rather than keep a picture with holes in it.
      if (found.any((c) => c.file == null && !c.none)) return null;
      final files = [for (final c in found) c.file?.path];
      if (p.color == null) return {'back': _shades(covers.first, .11), 'covers': files};
      final look = looksOf(p);
      return {
        'back': [look.back.toARGB32()],
        'ink': look.under.toARGB32(),
        'bars': look.heights,
        'covers': files,
      };
    });
  }

  static List<int> _shades(String id, double end) {
    final hue = hueOf(id);
    return [HSLColor.fromAHSL(1, hue, .26, .27).toColor().toARGB32(), HSLColor.fromAHSL(1, hue, .30, end).toColor().toARGB32()];
  }

  static Plan _bars(String album) =>
      {'back': _shades(album, .11), 'ink': HSLColor.fromAHSL(1, hueOf(album), .24, .62).toColor().toARGB32()};

  static Plan _letters(Artist a) {
    final id = a.id.isEmpty ? a.name : a.id, text = initials(a.name);
    return {'back': _shades(id, .13), 'ink': HSLColor.fromAHSL(1, hueOf(id), .30, .76).toColor().toARGB32(), 'text': text.isEmpty ? '?' : text};
  }

  Future<({File? file, bool none})> _cover(String album, String image) async {
    final here = _app.downloads.coverFor(album);
    if (here != null && await here.exists()) return (file: here, none: false);
    final url = _app.api.coverUrl(image, 'medium');
    return url == null ? (file: null, none: true) : _fetch(url);
  }

  /// [none] means there is no such picture, and not that the server is away.
  Future<({File? file, bool none})> _fetch(String url) async {
    try {
      if (!_app.reachable.value) {
        final kept = await coverCache.getFileFromCache(url);
        return (file: kept?.file, none: kept == null);
      }
      final f = await coverCache.getSingleFile(url, headers: _app.api.pictureHeaders).timeout(const Duration(seconds: 7));
      return (file: f, none: false);
    } on HttpExceptionWithStatus catch (e) {
      return (file: null, none: e.statusCode == 404);
    } on Exception {
      return (file: null, none: false);
    }
  }
}
