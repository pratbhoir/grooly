// Has the server scan for new music, and follows a scan that is already running.
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:grooly/core/scan.dart';
import 'package:grooly/main.dart';

import 'harness.dart';

void main() {
  test('messages', () {
    ScanState at(int done, int all) => LibraryScan.describe((running: true, done: done, all: all));
    expect(at(3, 12).share, .25);
    expect(at(0, 1).share, isNull);
    expect(at(12, 12).text, 'Updating your library');
    expect(at(0, 0).text, 'Looking through your folders');
  });

  final h = Harness(1991)..hooks();
  Future<int> scans() async => ((await h.demo('/demo/scans'))! as Map)['count'] as int;

  testWidgets(
    'scan',
    (tester) => h.run(tester, () async {
      await tester.pumpWidget(RepaintBoundary(key: h.key, child: const Starter()));
      await h.until(find.text('Scan code'), 'Connect');
      final app = await h.signIn();
      await h.press(find.text('Library'), 'Library');
      await h.press(find.text('Albums').hitTestable(), 'Albums');
      await h.wait(900);
      expect(find.text('Fresh Paint'), findsNothing);
      await h.press(find.byTooltip('Scan for new music'), 'scan');
      await h.press(find.byTooltip('Settings').hitTestable(), 'Settings');
      await h.until(find.textContaining('Reading new songs,'), 'progress');
      await h.shot('90-scanning');
      // Asking again while it runs does not start a second one.
      await app.scan.start();
      await h.until(find.text('2 songs added to your library'), 'result');
      await h.shot('91-result');
      expect(await scans(), 1);
      await h.press(find.byTooltip('Back').hitTestable(), 'back');
      await h.until(find.text('Fresh Paint'), 'the new album, without a refresh');
      await h.shot('92-library');

      // One started elsewhere is followed, not doubled.
      await app.api.startScan();
      await h.wait(400);
      await h.press(find.byTooltip('Scan for new music'), 'scan');
      await h.until(find.text('Your library is up to date'), 'nothing new');
      expect(await scans(), 2);

      // An ordinary account is told so, and has no button.
      await h.demo('/demo/owner?on=0');
      app.reachable.value = false;
      await h.wait(300);
      app.reachable.value = true;
      await h.wait(900);
      expect(find.byTooltip('Scan for new music'), findsNothing);
      await h.press(find.byTooltip('Settings').hitTestable(), 'Settings');
      await h.until(find.text('Only the account that manages the server can do this'), 'reason');
      final said = app.scan.news.first;
      await app.scan.start();
      expect(await said, contains('Only the account that manages'));
    }),
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
