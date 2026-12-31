import 'dart:math';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import 'theme.dart';

/// Two colours taken from a cover: [main] fills the page, [glow] lights the top right corner.
@immutable
class Tint {
  const Tint(this.main, this.glow);
  final Color main, glow;
  static const neutral = Tint(Shade.neutralTint, Shade.neutralTint);

  static Tint lerp(Tint a, Tint b, double t) => Tint(Color.lerp(a.main, b.main, t)!, Color.lerp(a.glow, b.glow, t)!);

  @override
  bool operator ==(Object other) => other is Tint && other.main == main && other.glow == glow;
  @override
  int get hashCode => Object.hash(main, glow);
}

/// The colour of an album or artist without a picture. The web client works it
/// out the same way, so both show the same one.
double hueOf(String id) => id.codeUnits.fold(217, (h, c) => (h * 31 + c) % 360).toDouble();

/// What the page takes from an album without a cover.
Tint tintFor(String album) {
  if (album.isEmpty) return Tint.neutral;
  final h = hueOf(album);
  return Tint(readable(HSLColor.fromAHSL(1, h, .32, .24).toColor(), 7), readable(HSLColor.fromAHSL(1, h, .32, .34).toColor(), 4.5));
}

/// Reads the colours of [image] from a small copy.
Future<Tint> tintOf(ui.Image image) async {
  final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
  return data == null ? Tint.neutral : tintFromPixels(data.buffer.asUint8List());
}

/// [rgba] holds four bytes per pixel. Colours are grouped into 24 hues and scored
/// by how much of the cover they fill and how strong they are.
Tint tintFromPixels(Uint8List rgba) {
  const buckets = 24;
  final weight = List.filled(buckets, 0.0);
  final hx = List.filled(buckets, 0.0), hy = List.filled(buckets, 0.0);
  final sat = List.filled(buckets, 0.0);
  var pixels = 0, coloured = 0.0;

  for (var i = 0; i + 3 < rgba.length; i += 4) {
    if (rgba[i + 3] < 128) continue;
    pixels++;
    final c = HSVColor.fromColor(Color.fromARGB(255, rgba[i], rgba[i + 1], rgba[i + 2]));
    // Near-black and near-grey pixels have an unreliable hue.
    if (c.value < .12 || c.saturation < .12) continue;
    final strength = c.saturation * (0.35 + 0.65 * c.value);
    final b = (c.hue / 360 * buckets).floor() % buckets;
    final a = c.hue * pi / 180;
    weight[b] += strength;
    hx[b] += cos(a) * strength;
    hy[b] += sin(a) * strength;
    sat[b] += c.saturation * strength;
    coloured += strength;
  }
  // Under 3% colour means a black-and-white cover: stay neutral, never invent a hue.
  if (pixels == 0 || coloured / pixels < .03) return Tint.neutral;

  double near(int b) => weight[b] + .5 * (weight[(b + 1) % buckets] + weight[(b + buckets - 1) % buckets]);
  int gap(int a, int b) => min((a - b).abs(), buckets - (a - b).abs());

  var first = 0;
  for (var b = 1; b < buckets; b++) {
    if (near(b) > near(first)) first = b;
  }
  while (weight[first] == 0) {
    first = (first + 1) % buckets;
  }
  int? second;
  for (var b = 0; b < buckets; b++) {
    if (gap(b, first) >= 2 && weight[b] > coloured * .06 && (second == null || weight[b] > weight[second])) second = b;
  }

  Color colour(int b, double lightness, double maxSat) {
    final hue = (atan2(hy[b], hx[b]) * 180 / pi + 360) % 360;
    final s = (sat[b] / weight[b] * .7).clamp(.12, maxSat);
    return HSLColor.fromAHSL(1, hue, s, lightness).toColor();
  }

  final main = readable(colour(first, .30, .46), 7);
  final glow = readable(second == null ? colour(first, .42, .5) : colour(second, .42, .56), 4.5);
  return Tint(main, glow);
}

double contrastWithWhite(Color c) => 1.05 / (c.computeLuminance() + .05);

/// Darkens [c] until white text on it reaches [ratio]:1.
Color readable(Color c, double ratio) {
  var h = HSLColor.fromColor(c);
  while (contrastWithWhite(h.toColor()) < ratio && h.lightness > .02) {
    h = h.withLightness(h.lightness - .01);
  }
  return h.toColor();
}

/// The artwork fade. Five eased steps avoid the visible edge that a plain
/// two-colour gradient has. [reach] is where the colour has gone, from 0 to 1.
class Fade extends Decoration {
  const Fade(this.tint, {this.end = Shade.page, this.reach = .62, this.glow = true});
  final Tint tint;
  final Color end;
  final double reach;
  final bool glow;

  @override
  Fade? lerpFrom(Decoration? a, double t) => a is Fade
      ? Fade(
          Tint.lerp(a.tint, tint, t),
          end: Color.lerp(a.end, end, t)!,
          reach: ui.lerpDouble(a.reach, reach, t)!,
          glow: glow,
        )
      : null;

  @override
  BoxPainter createBoxPainter([VoidCallback? onChanged]) => _FadePainter(this);

  @override
  bool operator ==(Object other) =>
      other is Fade && other.tint == tint && other.end == end && other.reach == reach && other.glow == glow;
  @override
  int get hashCode => Object.hash(tint, end, reach, glow);
}

class _FadePainter extends BoxPainter {
  _FadePainter(this.f);
  final Fade f;

  @override
  void paint(Canvas canvas, Offset offset, ImageConfiguration configuration) {
    final rect = offset & (configuration.size ?? Size.zero);
    if (rect.isEmpty) return;
    Color mix(double k) => Color.lerp(f.end, f.tint.main, k)!;
    canvas.drawRect(
      rect,
      Paint()
        ..isAntiAlias = false
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [mix(1), mix(.82), mix(.48), mix(.16), f.end],
          stops: [0, f.reach * .3, f.reach * .6, f.reach * .85, f.reach],
        ).createShader(rect),
    );
    if (!f.glow) return;
    // An ellipse from the top right corner, 90% of the width and 42% of the height.
    canvas
      ..save()
      ..clipRect(rect)
      ..translate(rect.right, rect.top)
      ..scale(1, rect.height * .42 / (rect.width * .9));
    final r = rect.width * .9;
    canvas
      ..drawCircle(
        Offset.zero,
        r,
        Paint()
          ..shader = RadialGradient(
            colors: [f.tint.glow.withValues(alpha: .69), f.tint.glow.withValues(alpha: 0)],
          ).createShader(Rect.fromCircle(center: Offset.zero, radius: r)),
      )
      ..restore();
  }
}
