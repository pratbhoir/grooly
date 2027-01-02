import 'package:material_ui/material_ui.dart';

import '../core/answers.dart';
import '../core/models.dart';
import 'cover.dart';
import 'playlists.dart';

const _shapes = [
  [38, 66, 84, 54], [62, 84, 48, 70], [78, 52, 70, 40], [30, 50, 68, 86], [84, 40, 84, 40], [52, 86, 72, 60], [86, 66, 48, 30], //
];
const _hues = [283.0, 200.0, 131.0, 328.0, 224.0, 26.0, 172.0, 350.0];

/// Which of the shapes a list gets. The web client counts in the same way.
int shapeOf(String key) => key.codeUnits.fold(7, (h, c) => (h * 31 + c) & 0xffffffff) % _shapes.length;

/// The bars of a list the server makes, and its colours. Android Auto gets the same picture.
({List<int> heights, Color back, Color under}) looksOf(Playlist list) {
  final hue = _hues[(list.color ?? 0) % _hues.length];
  final key = list.id.startsWith(autoMark) ? list.id.substring(autoMark.length) : list.id;
  return (
    heights: _shapes[shapeOf(key)],
    back: HSLColor.fromAHSL(1, hue, .40, .14).toColor(),
    under: HSLColor.fromAHSL(1, hue, .34, .34).toColor(),
  );
}

/// Part of a cover, as wide as the bar and as high.
class _Bar extends StatelessWidget {
  const _Bar(this.cover, this.width, this.height, this.under);
  final String? cover;
  final double width, height;
  final Color under;

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(width),
        child: ColoredBox(
          color: under,
          child: SizedBox(
            width: width,
            height: height,
            child: cover == null
                ? null
                : OverflowBox(
                    minWidth: 0,
                    minHeight: 0,
                    maxWidth: height,
                    maxHeight: height,
                    child: Cover(image: cover!, albumId: cover!, size: height, radius: 0),
                  ),
          ),
        ),
      );
}

/// The picture of a list the server makes: four sound bars filled with its albums.
class BarsArt extends StatelessWidget {
  const BarsArt(this.list, {super.key, this.size = 54, this.radius = 4});
  final Playlist list;
  final double size, radius;

  @override
  Widget build(BuildContext context) {
    final look = looksOf(list), covers = list.images;
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: look.back,
          borderRadius: BorderRadius.circular(radius),
        ),
        child: Row(mainAxisAlignment: MainAxisAlignment.center, spacing: size * .055, children: [
          for (final (i, h) in look.heights.indexed)
            _Bar(covers.isEmpty ? null : covers[i % covers.length], size * .15, size * h / 100, look.under),
        ]),
      ),
    );
  }
}

/// The picture of any playlist.
Widget artOf(Playlist p, {double size = 54, double radius = 4}) =>
    p.color == null ? PlaylistArt(p.images, size: size, radius: radius) : BarsArt(p, size: size, radius: radius);

/// Five large bars for the welcome.
class BarsWall extends StatelessWidget {
  const BarsWall(this.covers, {super.key, this.height = 132});
  final List<String> covers;
  final double height;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: SizedBox(
          height: height,
          child: Row(mainAxisAlignment: MainAxisAlignment.center, spacing: height * .1, children: [
            for (final (i, h) in const [.5, .85, 1.0, .7, .42].indexed)
              _Bar(covers.isEmpty ? null : covers[i % covers.length], height * .3, height * h, const Color(0xFF3B2A60)),
          ]),
        ),
      );
}
