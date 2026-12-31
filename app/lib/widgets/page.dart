import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../core/theme.dart';
import '../core/tint.dart';
import 'cover.dart';

/// A page with a back button whose title appears once the large one has scrolled
/// away. With [tint], the artwork fade scrolls with the content.
class ScrollingPage extends ConsumerStatefulWidget {
  const ScrollingPage({
    super.key,
    required this.title,
    required this.slivers,
    this.tint,
    this.header,
    this.showTitleAfter = 0,
    this.actions = const [],
    this.bottom,
  });
  final String title;
  final List<Widget> slivers;
  final (String, String)? tint;

  /// Drawn from the very top of the screen, behind the status bar.
  final Widget? header;
  final double showTitleAfter;
  final List<Widget> actions;

  /// Stays below the content while it scrolls.
  final Widget? bottom;

  @override
  ConsumerState<ScrollingPage> createState() => _ScrollingPageState();
}

class _ScrollingPageState extends ConsumerState<ScrollingPage> {
  final _scroll = ScrollController();
  Tint? _tint;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final key = widget.tint;
    if (key != null) _tint = ref.watch(tintProvider(key)).value ?? _tint;
    final top = MediaQuery.paddingOf(context).top;
    final fadeHeight = MediaQuery.sizeOf(context).height * .9;

    return Scaffold(
      bottomNavigationBar: widget.bottom,
      body: Stack(children: [
        if (key != null)
          AnimatedBuilder(
            animation: _scroll,
            builder: (_, child) {
              final y = _scroll.hasClients ? _scroll.offset : 0.0;
              return Positioned(top: y > 0 ? -y : 0, left: 0, right: 0, height: fadeHeight, child: child!);
            },
            child: AnimatedOpacity(
              opacity: _tint == null ? 0 : 1,
              duration: const Duration(milliseconds: 300),
              child: DecoratedBox(decoration: Fade(_tint ?? Tint.neutral, reach: .72)),
            ),
          ),
        CustomScrollView(controller: _scroll, slivers: [
          if (widget.header != null)
            SliverToBoxAdapter(child: widget.header)
          else
            SliverPadding(padding: EdgeInsets.only(top: top + 52)),
          ...widget.slivers,
          const SliverPadding(padding: EdgeInsets.only(bottom: 28)),
        ]),
        AnimatedBuilder(
          animation: _scroll,
          builder: (context, _) {
            final y = _scroll.hasClients ? _scroll.offset : 0.0;
            // Fades in over 40 pixels, following the finger.
            final shown = widget.showTitleAfter == 0 ? 1.0 : ((y - widget.showTitleAfter) / 40).clamp(0.0, 1.0);
            final base = Color.lerp(Shade.page, _tint?.main ?? Shade.page, .35)!;
            return DecoratedBox(
              decoration: BoxDecoration(
                color: base.withValues(alpha: widget.showTitleAfter == 0 ? (y > 4 ? 1 : 0) : shown),
              ),
              child: Padding(
                padding: EdgeInsets.fromLTRB(4, top, 4, 0),
                child: SizedBox(
                  height: 52,
                  child: Row(children: [
                    IconButton(
                      onPressed: () => Navigator.maybePop(context),
                      tooltip: 'Back',
                      icon: const Icon(Icons.arrow_back_rounded),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: ExcludeSemantics(
                        excluding: shown < 1,
                        child: Opacity(
                          opacity: shown,
                          child: Text(
                            widget.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.5),
                            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
                          ),
                        ),
                      ),
                    ),
                    ...widget.actions,
                  ]),
                ),
              ),
            );
          },
        ),
      ]),
    );
  }
}
