import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'core/app.dart';
import 'core/theme.dart';
import 'nav.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  // A car or a headset starts the app without its screen. The services open all the same, and
  // nothing here may wait for the screen: Android would never answer.
  final opening = Opening();
  _dress();
  AppLifecycleListener(onResume: _dress);
  // Covers fill the screen while scrolling, so more of them are kept decoded.
  PaintingBinding.instance.imageCache.maximumSizeBytes = 160 << 20;
  runApp(Starter(opening: opening));
}

/// The bars of the phone at the top and bottom. Asked for again when a screen comes later.
void _dress() {
  SystemChrome.setSystemUIOverlayStyle(barStyle);
  unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
}

/// The services being opened, with or without a screen.
class Opening {
  Opening() {
    app = App.open((s) => stage.value = s)..ignore();
  }
  final stage = ValueNotifier('');
  late final Future<App> app;
}

/// Opens the app's services. Something is on screen from the first moment, and a
/// step that gets stuck or fails is named instead of leaving a blank screen.
class Starter extends StatefulWidget {
  const Starter({super.key, this.opening});

  /// Null opens the services together with the screen, as tests do.
  final Opening? opening;
  @override
  State<Starter> createState() => _StarterState();
}

class _StarterState extends State<Starter> {
  App? _app;
  GoRouter? _router;
  late final _opening = widget.opening ?? Opening();
  Object? _error;
  Timer? _patience;
  var _slow = false;

  @override
  void initState() {
    super.initState();
    _patience = Timer(const Duration(seconds: 6), () => setState(() => _slow = true));
    _opening.stage.addListener(_moved);
    _open();
  }

  void _moved() {
    if (_slow && mounted) setState(() {});
  }

  Future<void> _open() async {
    try {
      final app = await _opening.app;
      _patience?.cancel();
      if (!mounted) return;
      setState(() {
        _app = app;
        _router = buildRouter(app);
      });
    } catch (e) {
      _patience?.cancel();
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  void dispose() {
    _patience?.cancel();
    _opening.stage.removeListener(_moved);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = _app;
    if (app != null) {
      return ProviderScope(
        // Riverpod retries failed requests by itself. The app does it when the server returns.
        retry: (_, _) => null,
        overrides: [appProvider.overrideWithValue(app)],
        child: GroolyApp(router: _router!),
      );
    }
    final text = _error != null
        ? 'Could not open ${_opening.stage.value}.\n\n$_error\n\nClose the app fully and open it again.'
        : _slow
            ? 'Still opening ${_opening.stage.value}'
            : '';
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      home: Scaffold(
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(36),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(_error == null ? Icons.graphic_eq_rounded : Icons.error_outline_rounded, size: 64),
              const SizedBox(height: 24),
              if (_error == null) const SizedBox(width: 120, child: LinearProgressIndicator(minHeight: 2)),
              const SizedBox(height: 24),
              SelectableText(text, textAlign: TextAlign.center, style: Type.second.copyWith(fontSize: 15)),
            ]),
          ),
        ),
      ),
    );
  }
}

class GroolyApp extends StatelessWidget {
  const GroolyApp({super.key, required this.router});
  final GoRouter router;

  @override
  Widget build(BuildContext context) => MaterialApp.router(
        title: 'Grooly',
        debugShowCheckedModeBanner: false,
        theme: buildTheme(),
        routerConfig: router,
      );
}
