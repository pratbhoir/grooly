import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'core/app.dart';
import 'core/theme.dart';
import 'nav.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(barStyle);
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  // Covers fill the screen while scrolling, so more of them are kept decoded.
  PaintingBinding.instance.imageCache.maximumSizeBytes = 160 << 20;
  runApp(const Starter());
}

/// Opens the app's services. Something is on screen from the first moment, and a
/// step that gets stuck or fails is named instead of leaving a blank screen.
class Starter extends StatefulWidget {
  const Starter({super.key});
  @override
  State<Starter> createState() => _StarterState();
}

class _StarterState extends State<Starter> {
  App? _app;
  GoRouter? _router;
  var _stage = '';
  Object? _error;
  Timer? _patience;
  var _slow = false;

  @override
  void initState() {
    super.initState();
    _patience = Timer(const Duration(seconds: 6), () => setState(() => _slow = true));
    _open();
  }

  Future<void> _open() async {
    try {
      final app = await App.open((s) {
        _stage = s;
        if (_slow && mounted) setState(() {});
      });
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
        ? 'Could not open $_stage.\n\n$_error\n\nClose the app fully and open it again.'
        : _slow
            ? 'Still opening $_stage'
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
