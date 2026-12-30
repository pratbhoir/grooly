// Looks up missing lyrics, and downloads a whole folder to a real disk.
import 'dart:io';

import 'package:background_downloader/background_downloader.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:grooly/core/models.dart';
import 'package:grooly/main.dart';
import 'package:grooly/player/player.dart';

import 'harness.dart';

void main() {
  final h = Harness(1987)..hooks();
  testWidgets(
    'lyrics and folders',
    (tester) => h.run(tester, () async {
      await tester.pumpWidget(RepaintBoundary(key: h.key, child: const Starter()));
      await h.until(find.text('Scan code'), 'Connect');
      final app = await h.signIn();
      final albums = await app.api.albums(0, sort: 'name');
      final low = await app.api.album(albums.items.firstWhere((a) => a.title == 'Low Tide').id);
      await app.player.playAll(low.tracks, const PlaySource('', 'Songs', 'Songs'));
      await h.until(find.byTooltip('Pause'), 'mini player');
      await h.press(find.text(low.tracks.first.title).last, 'player');
      // A song whose file has no words, with a server that may not look online.
      await h.demo('/demo/online?on=0');
      final tracks = await app.api.folderTracks('/music');
      expect(tracks.length, 60);
      final none = <Track>[];
      for (final t in tracks) {
        if (Lyrics.of((await app.api.lyrics(t)).body) == null) none.add(t);
      }
      final hopeless = none.where((t) => t.title == 'Tail Lights').toList();
      stdout.writeln('NO LYRICS ${none.map((t) => t.title).toList()}');
      final findable = none.firstWhere((t) => t.title != 'Tail Lights');
      await app.player.playAll([findable, ...hopeless], app.player.now.value.source);
      await h.press(find.text('Lyrics'), 'Lyrics');
      await h.until(find.textContaining('The owner can turn on online lyrics'), 'no lyrics message');
      await h.shot('12b-no-lyrics');
      // Now it may.
      await h.demo('/demo/online?on=1');
      await h.press(find.text('Check again'), 'again');
      await h.until(find.textContaining('Looking online'), 'searching');
      await h.shot('12c-searching');
      await h.until(find.byWidgetPredicate((w) => w.runtimeType.toString() == 'SyncedLyrics'), 'lyrics found online');
      await app.player.playAll(hopeless, app.player.now.value.source);
      await h.until(find.textContaining('also looked online and found none'), 'nothing online either');
      await h.shot('12d-none-online');
      // Found once, kept on the phone, although the server no longer looks online.
      await h.demo('/demo/online?on=0');
      await app.player.playAll([findable], app.player.now.value.source);
      await h.until(find.byWidgetPredicate((w) => w.runtimeType.toString() == 'SyncedLyrics'), 'lyrics kept');
      await h.press(find.byTooltip('Close lyrics'), 'close');
      await app.player.playAll(low.tracks, app.player.now.value.source, start: 0);
      await h.wait(500);
      await h.press(find.byTooltip('Close player'), 'close');
      app.settings.change((x) => x.copyWith(wifiOnly: false));
      await h.press(find.text('Library').last, 'tab');
      await h.press(find.text('Folders'), 'Folders');
      await h.shot('14a-folders');
      await h.press(find.byTooltip('More options for Mara Voss'), 'folder menu');
      await h.shot('14b-folder-menu');
      await h.press(find.text('Download'), 'Download');
      await h.until(find.textContaining('Downloading 13 songs'), 'message');
      expect(app.downloads.value.groups['folder:/music/Mara Voss']!.ids.length, 13);
      await h.shot('14c-folder-started');
      // The transfer itself is Android code, so the files are put in place here.
      final waiting = app.downloads.value.active.toList();
      expect(waiting.length, 13);
      for (final (i, x) in waiting.indexed) {
        final task = DownloadTask(taskId: x.track.id, url: '${app.api.fileUri(x.track)}', filename: x.fileName);
        await app.downloads.receive(TaskProgressUpdate(task, .5, 1000));
        if (i == 6) await h.shot('14f-half');
        final c = HttpClient();
        final r = await c.getUrl(app.api.fileUri(x.track));
        app.api.session!.headers.forEach(r.headers.set);
        final got = await r.close();
        expect(got.statusCode, 200);
        final data = await got.fold(<int>[], (a, b) => a..addAll(b));
        c.close();
        final f = File('${h.dir.path}/music/${x.fileName}');
        await f.parent.create(recursive: true);
        // One file arrives cut short, and must not count as saved.
        await f.writeAsBytes(i == 12 ? data.sublist(0, 500) : data);
        await app.downloads.receive(TaskProgressUpdate(task, .9, data.length));
        await app.downloads.receive(TaskStatusUpdate(task, TaskStatus.complete));
      }
      expect(app.downloads.value.done.length, 12);
      expect(app.downloads.value.active.single.error, 'The file arrived incomplete');

      await h.press(find.text('Mara Voss').first, 'folder');
      await h.until(find.text('3 folders, 13 songs').hitTestable(), 'folder page');
      expect(find.text('2 of 3 on this phone').evaluate().length + find.text('3 of 4 on this phone').evaluate().length +
          find.text('5 of 6 on this phone').evaluate().length, 1);
      await h.shot('14d-folder-page');
      await h.press(find.byIcon(Icons.play_arrow_rounded).hitTestable(), 'play folder');
      await h.wait(800);
      expect(app.player.now.value.queue.length, 13);
      expect(app.player.now.value.source.code, 'folder:/music/Mara Voss');
      await h.press(find.byTooltip('Back').hitTestable(), 'back');
      await h.press(find.byTooltip('Clear filter'), 'clear');
      await h.press(find.text('Downloads').first, 'Downloads');
      await h.shot('14e-downloads');
      // With the server gone, the folder still opens and plays what is on the phone.
      h.server.kill();
      await app.api.ping();
      expect((await app.folderTracks('/music/Mara Voss/')).length, 12);
      await h.press(find.text('Mara Voss').first, 'folder');
      await h.until(find.text('3 folders, 13 songs').hitTestable(), 'folder page');
      await h.press(find.byTooltip('Shuffle').hitTestable(), 'shuffle folder');
      await h.wait(800);
      expect(app.player.now.value.queue.length, 12);
      await h.press(find.byTooltip('Back').hitTestable(), 'back');
      await h.press(find.byTooltip('Remove Mara Voss from this phone'), 'remove');
      await h.shot('14g-remove');
      await h.press(find.text('Remove'), 'yes');
      await h.wait(800);
      expect(app.downloads.value.songs, isEmpty);
      expect(await Directory('${h.dir.path}/music').list().length, 0);
    }),
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
