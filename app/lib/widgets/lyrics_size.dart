import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/app.dart';
import '../core/theme.dart';
import 'common.dart';

/// Sizes of the words on the lyrics page, before the phone's own text size is applied.
const lyricSizes = {22: 'Small', 27: 'Standard', 33: 'Large', 40: 'Extra large'};

/// A slider under the lyrics, which stay in view and change with it.
Future<void> showLyricsSize(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      showDragHandle: true,
      barrierColor: Colors.transparent,
      builder: (_) => const _Size(),
    );

class _Size extends ConsumerWidget {
  const _Size();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final size = ref.watch(settingsProvider.select((s) => s.lyricSize));
    final sizes = lyricSizes.keys.toList();
    final at = sizes.indexOf(size).clamp(0, sizes.length - 1);
    const letter = TextStyle(fontWeight: FontWeight.w700);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(gutter + 4, 0, gutter + 4, 16),
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.4,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Row(children: [
              Expanded(child: Semantics(header: true, child: const Text('Lyrics size', style: Type.title))),
              Text(lyricSizes[sizes[at]]!, style: Type.second),
            ]),
            Row(children: [
              ExcludeSemantics(child: Text('A', style: letter.copyWith(fontSize: 16))),
              Expanded(
                child: Slider(
                  value: at.toDouble(),
                  max: sizes.length - 1,
                  divisions: sizes.length - 1,
                  semanticFormatterCallback: (v) => lyricSizes[sizes[v.round()]]!,
                  onChanged: (v) => ref.read(appProvider).settings.change((s) => s.copyWith(lyricSize: sizes[v.round()])),
                ),
              ),
              ExcludeSemantics(child: Text('A', style: letter.copyWith(fontSize: 27))),
            ]),
          ]),
        ),
      ),
    );
  }
}
