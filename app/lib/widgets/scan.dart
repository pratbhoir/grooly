import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app.dart';
import '../core/theme.dart';
import 'common.dart';

String _words(String text, double? share) => share == null ? text : '$text, ${(share * 100).round()}%';

/// In the Library heading. Shown only to accounts the server lets scan.
class ScanButton extends ConsumerWidget {
  const ScanButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scan = ref.watch(scanProvider);
    if (scan == null && !(ref.watch(adminProvider).value ?? false)) return const SizedBox.shrink();
    if (scan != null) {
      return IconButton(
        onPressed: () => say(context, _words(scan.text, scan.share)),
        tooltip: _words(scan.text, scan.share),
        icon: SizedBox.square(
          dimension: 20,
          child: CircularProgressIndicator(value: scan.share, strokeWidth: 2.5, backgroundColor: Colors.white24),
        ),
      );
    }
    return IconButton(
      onPressed: () {
        say(context, 'Looking for new music on your server');
        ref.read(appProvider).scan.start();
      },
      tooltip: 'Scan for new music',
      icon: const Icon(Icons.sync_rounded),
    );
  }
}

/// The same in Settings, with room for words.
class ScanTile extends ConsumerWidget {
  const ScanTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scan = ref.watch(scanProvider);
    final away = !ref.watch(reachableProvider);
    final admin = ref.watch(adminProvider).value;
    final ready = scan == null && !away && (admin ?? false);
    return Column(children: [
      ListTile(
        enabled: ready || scan != null,
        title: const Text('Scan for new music', style: TextStyle(fontSize: 16)),
        subtitle: Text(
          scan != null
              ? _words(scan.text, scan.share)
              : away
                  ? 'Your server is out of reach'
                  : admin == false
                      ? 'Only the account that manages the server can do this'
                      : 'Finds songs you added to or removed from your server\'s folders',
          style: Type.second,
        ),
        trailing: scan == null ? const Icon(Icons.sync_rounded) : null,
        onTap: ready ? () => ref.read(appProvider).scan.start() : null,
      ),
      if (scan != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(gutter, 0, gutter, 8),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: LinearProgressIndicator(value: scan.share, minHeight: 3),
          ),
        ),
    ]);
  }
}
