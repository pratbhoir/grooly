// The last part of the settings: versions, links to GitHub, and what a problem report says.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:grooly/main.dart';
import 'package:grooly/widgets/about.dart';
import 'package:material_ui/material_ui.dart';

import 'harness.dart';

void main() {
  test('the version is the same everywhere', () {
    expect(File('pubspec.yaml').readAsStringSync(), contains('version: $appVersion+'));
    expect(File('../server/api/server.go').readAsStringSync(), contains('var Version = "$appVersion"'));
  });

  test('which version is older', () {
    for (final (a, b, older) in [
      ('0.2.0', '0.3.0', true), ('0.3.0', '0.3.0', false), ('0.4.0', '0.3.0', false), ('0.9.0', '0.10.0', true),
      ('1.0.0', '0.10.0', false), ('dev', '0.3.0', false), ('', '0.3.0', false), //
    ]) {
      expect(isOlder(a, b), older, reason: '$a and $b');
    }
  });

  final h = Harness(2030)..hooks();
  testWidgets(
    'about',
    (tester) => h.run(tester, () async {
      final visited = <String>[];
      var browser = true;
      h.binding.defaultBinaryMessenger
        ..setMockMethodCallHandler(const MethodChannel('app.grooly/share'), (c) async {
          if (c.method != 'visit') return null;
          visited.add(c.arguments as String);
          return browser;
        })
        ..setMockMethodCallHandler(const MethodChannel('app.grooly/phone'), (c) async => c.method == 'system' ? 'Android 16' : null);
      await tester.pumpWidget(RepaintBoundary(key: h.key, child: const Starter()));
      await h.signIn();
      await h.press(find.byTooltip('Settings'), 'Settings');

      Future<void> down() async {
        await tester.fling(find.byType(CustomScrollView).last, const Offset(0, -3000), 6000);
        await h.wait(1200);
      }

      await down();
      expect(find.text('App $appVersion, early version'), findsOneWidget);
      expect(find.text('Server 0.3.0'), findsOneWidget);
      await h.shot('90-about');

      await h.press(find.text('Source code on GitHub'), 'the code');
      await h.press(find.textContaining('s new'), 'what is new');
      expect(visited, [repo, '$repo/releases']);

      visited.clear();
      await h.press(find.text('Report a problem or share an idea'), 'report');
      await h.until(find.textContaining('Grooly 0.3.0, app $appVersion, Android 16. Never'), 'what goes along');
      await h.shot('91-about-tell');
      await h.press(find.text('Report a problem'), 'a problem');
      final report = Uri.parse(visited.single);
      expect('${report.origin}${report.path}', '$repo/issues/new');
      expect(report.queryParameters.keys, ['body']);
      expect(report.queryParameters['body'], endsWith('**Versions**\nGrooly 0.3.0, app $appVersion, Android 16\n'));
      expect(visited.single, isNot(anyOf(contains('127.0.0.1'), contains('demo'))));
      expect(find.text('Cancel'), findsNothing);

      visited.clear();
      await h.press(find.text('Report a problem or share an idea'), 'report again');
      await h.press(find.text('Share an idea'), 'an idea');
      expect(visited, ['$repo/discussions']);
      visited.clear();
      await h.press(find.text('Report a problem or share an idea'), 'report a third time');
      await h.press(find.text('Cancel'), 'cancel');
      expect(visited, isEmpty);

      browser = false;
      await h.press(find.text('Source code on GitHub'), 'the code without a browser');
      await h.until(find.text('No app on this phone can open web pages'), 'the reason');
      await h.wait(3500);

      await h.press(find.text('Licences'), 'licences');
      await h.until(find.text('Free software under GPL-3.0'), 'the licence page');
      await h.press(find.byTooltip('Back'), 'back');

      // An older server, and then none.
      await h.demo('/demo/version?is=0.2.0');
      await h.app.api.ping();
      await h.until(find.text('Server 0.2.0, older than the app'), 'the older server');

      // Large text on a small phone: the sheet scrolls, nothing is cut.
      await h.size(360, 640, text: 2);
      await down();
      await h.shot('92-about-large');
      await h.press(find.text('Report a problem or share an idea'), 'report with large text');
      await h.shot('93-about-tell-large');
      await tester.ensureVisible(find.text('Cancel'));
      await h.press(find.text('Cancel'), 'cancel with large text');
      await h.size(412, 915);

      h.server.kill();
      await h.app.api.ping();
      await down();
      await h.until(find.text('Server not in reach'), 'no server');
      await h.press(find.text('Report a problem or share an idea'), 'report without a server');
      await h.until(find.textContaining('App $appVersion, Android 16. Never'), 'only the app');
      await h.press(find.text('Cancel'), 'cancel at the end');
    }),
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
