import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app.dart';
import '../core/theme.dart';
import 'common.dart';

/// The same as in pubspec.yaml. A test compares the two.
const appVersion = '0.3.0';
const repo = 'https://github.com/pratbhoir/grooly';

/// GitHub's form for a new problem, with the versions written in it. The web client writes the same one.
String reportAt(String versions) =>
    '$repo/issues/new?body=${Uri.encodeComponent('**What happened?**\n\n\n**What did you expect?**\n\n\n**Versions**\n$versions\n')}';

/// Whether version [a] came before [b]. Anything that is not three numbers is not compared.
bool isOlder(String a, String b) {
  List<int>? parts(String v) {
    final m = RegExp(r'^(\d+)\.(\d+)\.(\d+)$').firstMatch(v);
    return m == null ? null : [for (var i = 1; i < 4; i++) int.parse(m[i]!)];
  }

  final x = parts(a), y = parts(b);
  if (x == null || y == null) return false;
  for (var i = 0; i < 3; i++) {
    if (x[i] != y[i]) return x[i] < y[i];
  }
  return false;
}

/// "Android 16", or only "Android" where the phone does not say.
Future<String> _system() async {
  try {
    return await const MethodChannel('app.grooly/phone').invokeMethod<String>('system') ?? 'Android';
  } on MissingPluginException {
    return 'Android';
  } on PlatformException {
    return 'Android';
  }
}

/// What this app is and where it comes from: the last part of the settings.
/// Grooly itself never contacts GitHub, it only opens these pages.
class About extends ConsumerWidget {
  const About({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final signedIn = ref.watch(sessionProvider.select((s) => s != null));
    final reachable = ref.watch(reachableProvider), server = ref.watch(serverVersionProvider);
    final there = signedIn && reachable ? server : '';
    final second = !signedIn
        ? null
        : !reachable
            ? 'Server not in reach'
            : server.isEmpty
                ? null
                : 'Server $server${isOlder(server, appVersion) ? ', older than the app' : ''}';

    Future<void> open(String address) async {
      if (!await ref.read(appProvider).shared.visit(address) && context.mounted) say(context, 'No app on this phone can open web pages');
    }

    Future<void> tell() async {
      final system = await _system();
      if (!context.mounted) return;
      final versions = [if (there.isNotEmpty) 'Grooly $there, app $appVersion' else 'App $appVersion', system].join(', ');
      final to = await showModalBottomSheet<String>(
        context: context,
        useRootNavigator: true,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (context) => _Tell(versions),
      );
      if (to != null && context.mounted) await open(to);
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const SectionTitle('About'),
      Container(
        margin: const EdgeInsets.fromLTRB(gutter, 4, gutter, 8),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: Shade.bar, borderRadius: BorderRadius.circular(16)),
        child: Row(children: [
          const ExcludeSemantics(child: _Logo()),
          const SizedBox(width: 16),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Grooly', style: TextStyle(fontSize: 18, height: 24 / 18, fontWeight: FontWeight.w700)),
              const Text('App $appVersion, early version', style: Type.second),
              if (second != null) Text(second, style: Type.second),
            ]),
          ),
        ]),
      ),
      _Row(const GithubMark(), 'Source code on GitHub', 'Free and open. Stars are welcome', () => open(repo), out: true),
      _Row(const Icon(Icons.auto_awesome_outlined), 'What\u2019s new', 'The changes in each version', () => open('$repo/releases'), out: true),
      _Row(const Icon(Icons.chat_outlined), 'Report a problem or share an idea', 'On GitHub, with a free account there', tell),
      _Row(const Icon(Icons.description_outlined), 'Licences', 'GPL-3.0, and the software inside',
          () => showLicensePage(context: context, applicationName: 'Grooly', applicationVersion: appVersion, applicationLegalese: 'Free software under GPL-3.0')),
      const Padding(
        padding: EdgeInsets.fromLTRB(gutter, 10, gutter, 24),
        child: Text('Grooly opens GitHub only when you tap a link.', style: Type.second),
      ),
    ]);
  }
}

class _Row extends StatelessWidget {
  const _Row(this.icon, this.title, this.sub, this.onTap, {this.out = false, this.tile});
  final Widget icon;
  final String title, sub;
  final VoidCallback onTap;

  /// Leads out of the app.
  final bool out;
  final Color? tile;

  @override
  Widget build(BuildContext context) => ListTile(
        leading: icon,
        iconColor: Shade.text,
        title: Text(title, style: const TextStyle(fontSize: 16)),
        subtitle: Text(sub, style: Type.second),
        trailing: out
            ? const Icon(Icons.arrow_outward_rounded, size: 20, color: Shade.soft, semanticLabel: 'Opens GitHub')
            : const Icon(Icons.chevron_right_rounded),
        tileColor: tile,
        shape: tile == null ? null : RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        onTap: onTap,
      );
}

/// Asks what somebody wants to share, and says what goes along. Gives back the page to open.
class _Tell extends StatelessWidget {
  const _Tell(this.versions);
  final String versions;

  @override
  Widget build(BuildContext context) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(gutter, 0, gutter, 20),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Semantics(header: true, child: const Text('What would you like to share?', style: Type.section)),
            const SizedBox(height: 4),
            const Text('GitHub opens next. What you write there is public.', style: Type.second),
            const SizedBox(height: 18),
            // A tile paints its colour on the nearest Material.
            Material(
              type: MaterialType.transparency,
              child: Column(children: [
                _Row(const Icon(Icons.warning_amber_rounded), 'Report a problem', 'Something does not work as it should',
                    () => Navigator.pop(context, reportAt(versions)), out: true, tile: Shade.raised),
                const SizedBox(height: 10),
                _Row(const Icon(Icons.lightbulb_outline_rounded), 'Share an idea', 'Or ask a question, in Discussions',
                    () => Navigator.pop(context, '$repo/discussions'), out: true, tile: Shade.raised),
              ]),
            ),
            const SizedBox(height: 18),
            const Text('Filled in for you in a problem report', style: TextStyle(fontSize: 14, height: 20 / 14, fontWeight: FontWeight.w500)),
            Text('$versions. Never your server\u2019s address, your name or your music.', style: Type.second),
            const SizedBox(height: 16),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Shade.raised, foregroundColor: Shade.text),
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
          ]),
        ),
      );
}

/// The sound bars of the app's icon.
class _Logo extends StatelessWidget {
  const _Logo();
  @override
  Widget build(BuildContext context) => Container(
        width: 56,
        height: 56,
        decoration: BoxDecoration(
          color: Shade.page,
          borderRadius: BorderRadius.circular(13),
          border: Border.all(color: const Color(0xFF3A3A3A)),
        ),
        child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          for (final h in const [8.8, 17.1, 24.4, 14.0])
            Container(
              width: 3.6,
              height: h,
              margin: const EdgeInsets.symmetric(horizontal: .9),
              decoration: BoxDecoration(color: Shade.text, borderRadius: BorderRadius.circular(2)),
            ),
        ]),
      );
}

/// GitHub's own mark, which it allows on links to GitHub.
class GithubMark extends StatelessWidget {
  const GithubMark({super.key});
  @override
  Widget build(BuildContext context) => const CustomPaint(size: Size.square(24), painter: _Mark());
}

class _Mark extends CustomPainter {
  const _Mark();

  // Drawn on a grid of 16.
  static final _path = Path()
    ..moveTo(8, 0)
    ..cubicTo(12.42, 0, 16, 3.58, 16, 8)
    ..arcToPoint(const Offset(10.55, 15.59), radius: const Radius.circular(8.013))
    ..cubicTo(10.15, 15.67, 10, 15.42, 10, 15.21)
    ..cubicTo(10, 14.94, 10.01, 14.08, 10.01, 13.01)
    ..cubicTo(10.01, 12.26, 9.76, 11.78, 9.47, 11.53)
    ..cubicTo(11.25, 11.33, 13.12, 10.65, 13.12, 7.58)
    ..cubicTo(13.12, 6.7, 12.81, 5.99, 12.3, 5.43)
    ..cubicTo(12.38, 5.23, 12.66, 4.41, 12.22, 3.31)
    ..cubicTo(12.22, 3.31, 11.55, 3.09, 10.02, 4.13)
    ..cubicTo(9.38, 3.95, 8.7, 3.86, 8.02, 3.86)
    ..cubicTo(7.34, 3.86, 6.66, 3.95, 6.02, 4.13)
    ..cubicTo(4.49, 3.1, 3.82, 3.31, 3.82, 3.31)
    ..cubicTo(3.38, 4.41, 3.66, 5.23, 3.74, 5.43)
    ..cubicTo(3.23, 5.99, 2.92, 6.71, 2.92, 7.58)
    ..cubicTo(2.92, 10.64, 4.78, 11.33, 6.56, 11.53)
    ..cubicTo(6.33, 11.73, 6.12, 12.08, 6.05, 12.6)
    ..cubicTo(5.59, 12.81, 4.44, 13.15, 3.72, 11.94)
    ..cubicTo(3.57, 11.7, 3.12, 11.11, 2.49, 11.12)
    ..cubicTo(1.82, 11.13, 2.22, 11.5, 2.5, 11.65)
    ..cubicTo(2.84, 11.84, 3.23, 12.55, 3.32, 12.78)
    ..cubicTo(3.48, 13.23, 4, 14.09, 6.01, 13.72)
    ..cubicTo(6.01, 14.39, 6.02, 15.02, 6.02, 15.21)
    ..cubicTo(6.02, 15.42, 5.87, 15.66, 5.47, 15.59)
    ..arcToPoint(const Offset(0, 8), radius: const Radius.circular(7.995))
    ..cubicTo(0, 3.58, 3.58, 0, 8, 0)
    ..close();

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..translate(size.width / 16, size.height / 16)
      ..scale(size.width * 14 / 16 / 16)
      ..drawPath(_path, Paint()..color = Shade.text);
  }

  @override
  bool shouldRepaint(_Mark old) => false;
}
