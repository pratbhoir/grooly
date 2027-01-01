import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app.dart';
import '../core/models.dart';
import '../core/settings.dart';
import '../core/theme.dart';
import '../widgets/common.dart';
import '../widgets/lyrics_size.dart';
import '../widgets/page.dart';
import '../widgets/scan.dart';
import '../widgets/server_card.dart';
import '../widgets/shelf.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final app = ref.watch(appProvider);
    final s = ref.watch(settingsProvider);
    final session = ref.watch(sessionProvider);
    final reachable = ref.watch(reachableProvider);
    final kept = ref.watch(aheadProvider).values.fold(0, (n, k) => n + k.size);
    final shelf = ref.watch(shelfProvider);
    void change(Settings Function(Settings) f) => app.settings.change(f);
    const title = TextStyle(fontSize: 16);

    return ScrollingPage(title: 'Settings', slivers: [
      SliverList.list(children: [
        ServerCard(
          session: session,
          reachable: reachable,
          retry: app.api.ping,
          signIn: () => context.push('/connect'),
          signOut: () => _signOut(context, ref),
        ),
        if (session != null) ...[const SectionTitle('Library'), const ScanTile()],
        const SectionTitle('Music'),
        ListTile(
          title: const Text('Playback', style: title),
          subtitle: Text(
            [s.fade ? 'Fades of ${s.fadeSeconds} s' : 'No gaps', s.even ? 'even volume' : 'volume as recorded', 'sleep timer'].join(', '),
            style: Type.second,
          ),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => context.push('/settings/playback'),
        ),
        if (session != null)
          ListTile(
            title: const Text('Music quality', style: title),
            subtitle: Text('Wi-Fi: ${s.wifi.label}. Mobile data: ${s.mobile.label}. Downloads: ${s.keep.label}', style: Type.second),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => context.push('/settings/quality'),
          ),
        if (session != null)
          SwitchListTile(
            title: const Text('Keep the queue ready', style: title),
            subtitle: Text(
              s.ready && kept > 0
                  ? 'Music goes on for a while without a network. ${bytes(kept)} used'
                  : 'Saves the next songs while one plays, so music goes on for a while without a network',
              style: Type.second,
            ),
            value: s.ready,
            onChanged: (v) => change((x) => x.copyWith(ready: v)),
          ),
        const SectionTitle('Downloads'),
        if (session != null)
          ListTile(
            title: const Text('Automatic downloads', style: title),
            subtitle: Text(
              !s.auto
                  ? 'Off. Can keep your most played songs, favourites and mixes on this phone'
                  : shelf.songs.isEmpty
                      ? shelfNote(context, shelf, s)
                      : '${plural(shelf.songs.length, 'song')} ready, ${bytes(shelf.used)}',
              style: Type.second,
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => context.push('/settings/automatic'),
          ),
        SwitchListTile(
          title: const Text('Only on Wi-Fi', style: title),
          subtitle: const Text('Applies to downloads you start yourself', style: Type.second),
          value: s.wifiOnly,
          onChanged: (v) => change((x) => x.copyWith(wifiOnly: v)),
        ),
        SwitchListTile(
          title: const Text('Save lyrics with songs', style: title),
          subtitle: const Text('When your server has them', style: Type.second),
          value: s.saveLyrics,
          onChanged: (v) => change((x) => x.copyWith(saveLyrics: v)),
        ),
        ListTile(
          title: const Text('Storage limit', style: title),
          subtitle: const Text('Downloads stop when they reach it', style: Type.second),
          trailing: DropdownButtonHideUnderline(
            child: DropdownButton<int>(
              value: s.limitGb,
              dropdownColor: Shade.raised,
              items: [
                for (final g in {2, 5, 10, 20, 50, 100, 0, s.limitGb})
                  DropdownMenuItem(value: g, child: Text(g == 0 ? 'No limit' : '$g GB')),
              ],
              onChanged: (v) => change((x) => x.copyWith(limitGb: v)),
            ),
          ),
        ),
        const SectionTitle('Lyrics'),
        SwitchListTile(
          title: const Text('English letters', style: title),
          subtitle: const Text('Writes Hindi, Urdu, Punjabi, Tamil and other scripts the way they sound, to sing along', style: Type.second),
          value: s.letters,
          onChanged: (v) => change((x) => x.copyWith(letters: v)),
        ),
        ListTile(
          title: const Text('Lyrics size', style: title),
          subtitle: const Text('Everything else follows your phone\'s text size', style: Type.second),
          trailing: DropdownButtonHideUnderline(
            child: DropdownButton<int>(
              value: lyricSizes.containsKey(s.lyricSize) ? s.lyricSize : 27,
              dropdownColor: Shade.raised,
              items: [for (final e in lyricSizes.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
              onChanged: (v) => change((x) => x.copyWith(lyricSize: v)),
            ),
          ),
        ),
        const SectionTitle('Listening'),
        if (session != null)
          ListTile(
            title: const Text('Your listening', style: title),
            subtitle: const Text('Time, top artists, albums and songs', style: Type.second),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: () => context.go('/library/listening'),
          ),
        SwitchListTile(
          title: const Text('Keep history', style: title),
          subtitle: const Text('Lists what you play on this phone. Your server still counts plays when this is off', style: Type.second),
          value: s.history,
          onChanged: (v) => change((x) => x.copyWith(history: v)),
        ),
        ValueListenableBuilder(
          valueListenable: app.plays.waiting,
          builder: (_, n, _) => ListTile(
            title: const Text('Plays to send', style: title),
            subtitle: Text(
              n == 0 ? 'Your server has all of them' : '${plural(n, 'play')} will be sent when your server is in reach',
              style: Type.second,
            ),
          ),
        ),
        const SectionTitle('Testing'),
        ListTile(
          title: const Text('Playback checks', style: title),
          subtitle: const Text('File types, screen-off playing and errors', style: Type.second),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => context.push('/settings/checks'),
        ),
        const SectionTitle('About'),
        ListTile(
          title: const Text('Grooly 0.2.0, early version', style: title),
          subtitle: const Text('Your music from your own server. Free software under GPL-3.0.', style: Type.second),
          onTap: () => showLicensePage(context: context, applicationName: 'Grooly'),
        ),
      ]),
    ]);
  }

  Future<void> _signOut(BuildContext context, WidgetRef ref) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Sign out?'),
        content: const Text('Downloaded music is removed from this phone. Nothing on your server changes.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Stay')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Sign out')),
        ],
      ),
    );
    if (yes ?? false) await ref.read(appProvider).signOut();
  }
}
