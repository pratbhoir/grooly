// Scanning the code that signs this phone in: a lit square, what to do, and what happened.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../core/session.dart';

const _green = Color(0xFF7EE29A), _amber = Color(0xFFFFCA6B), _faint = Color(0xFFD0D0D0);

/// Closes with the text of a good code, with '' to type the address instead, or with nothing on Back.
class ScanScreen extends StatefulWidget {
  const ScanScreen({super.key});
  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> {
  final _camera = MobileScannerController(formats: const [BarcodeFormat.qrCode]);
  var _found = false, _wrong = false;
  Timer? _forget, _leave;

  @override
  void dispose() {
    _forget?.cancel();
    _leave?.cancel();
    _camera.dispose();
    super.dispose();
  }

  void _read(String text) {
    if (_found) return;
    if (parsePairing(text) == null) {
      // Stays on the camera. The message goes once that code is out of sight.
      if (!_wrong) setState(() => _wrong = true);
      _forget?.cancel();
      _forget = Timer(const Duration(seconds: 3), () {
        if (mounted) setState(() => _wrong = false);
      });
      return;
    }
    _forget?.cancel();
    setState(() => _found = true);
    HapticFeedback.mediumImpact();
    // Long enough to see that it worked.
    _leave = Timer(const Duration(milliseconds: 600), () {
      if (mounted) context.pop(text);
    });
  }

  @override
  Widget build(BuildContext context) => AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light.copyWith(statusBarColor: Colors.transparent),
        child: Scaffold(
          backgroundColor: Colors.black,
          body: Stack(fit: StackFit.expand, children: [
            MobileScanner(
              controller: _camera,
              onDetect: (c) {
                final text = c.barcodes.firstOrNull?.rawValue;
                if (text != null) _read(text);
              },
              errorBuilder: (_, _) => const ColoredBox(color: Colors.black),
            ),
            // Only what lies over the picture follows the camera's state, never the picture itself.
            ValueListenableBuilder(
              valueListenable: _camera,
              builder: (context, camera, _) => Stack(fit: StackFit.expand, children: [
                if (camera.error case final e?) _broken(e) else _guide(),
                _top(camera),
              ]),
            ),
          ]),
        ),
      );

  Widget _top(MobileScannerState camera) {
    final lit = camera.torchState == TorchState.on;
    final light = camera.error == null && camera.torchState != TorchState.unavailable;
    ButtonStyle style(bool on) => IconButton.styleFrom(
        backgroundColor: on ? Colors.white : const Color(0x66000000),
        foregroundColor: on ? Colors.black : Colors.white,
        minimumSize: const Size(48, 48));
    return SafeArea(
      child: Align(
        alignment: Alignment.topCenter,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Row(children: [
            IconButton(
                style: style(false), tooltip: 'Back', onPressed: () => context.pop(), icon: const Icon(Icons.arrow_back_rounded)),
            Expanded(
              child: Text(camera.error == null ? 'Scan code' : '',
                  textAlign: TextAlign.center, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w500)),
            ),
            if (light)
              IconButton(
                  style: style(lit),
                  tooltip: lit ? 'Torch off' : 'Torch on',
                  onPressed: _camera.toggleTorch,
                  icon: Icon(lit ? Icons.flashlight_on_rounded : Icons.flashlight_on_outlined))
            else
              const SizedBox(width: 48),
          ]),
        ),
      ),
    );
  }

  Widget _guide() => LayoutBuilder(builder: (context, box) {
        final safe = MediaQuery.paddingOf(context);
        // With large letters the square gives up room to the words.
        final large = (MediaQuery.textScalerOf(context).scale(10) / 10).clamp(1.0, 1.5);
        final side = math.max(160.0, math.min(340.0, math.min(box.maxWidth * .8, box.maxHeight * .42 / large)));
        final top = math.max(safe.top + 68, box.maxHeight * .21 / large);
        final hole = Rect.fromLTWH((box.maxWidth - side) / 2, top, side, side);
        final colour = _found ? _green : (_wrong ? _amber : Colors.white);
        return Stack(children: [
          Positioned.fill(child: IgnorePointer(child: CustomPaint(painter: _Window(hole, colour)))),
          if (_found)
            Positioned.fromRect(
              rect: hole,
              child: const Center(
                child: CircleAvatar(
                    radius: 32, backgroundColor: _green, foregroundColor: Colors.black, child: Icon(Icons.check_rounded, size: 36)),
              ),
            ),
          Positioned(
            left: 24,
            right: 24,
            top: hole.bottom + 24,
            bottom: safe.bottom + 16,
            child: Column(children: [
              // Scrolls when the letters are large and the screen is short.
              Expanded(child: SingleChildScrollView(child: Semantics(liveRegion: true, child: _says()))),
              if (!_found)
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                        backgroundColor: const Color(0x2EFFFFFF), foregroundColor: Colors.white, minimumSize: const Size(0, 52)),
                    onPressed: () => context.pop(''),
                    child: const Text('Type the address instead', textAlign: TextAlign.center),
                  ),
                ),
            ]),
          ),
        ]);
      });

  Widget _says() {
    final (title, colour, more) = _found
        ? ('Code found', _green, 'Signing in to your server…')
        : _wrong
            ? ('That isn’t a Grooly code', _amber, 'Show the code from Settings › Devices in your browser. The camera keeps looking.')
            : ('Put the code inside the square', Colors.white, 'In Grooly in your browser, open Settings › Devices › Show code');
    return Column(spacing: 8, children: [
      Text(title,
          textAlign: TextAlign.center, style: TextStyle(fontSize: 18, height: 1.35, fontWeight: FontWeight.w500, color: colour)),
      Text(more, textAlign: TextAlign.center, style: const TextStyle(fontSize: 14, height: 1.5, color: _faint)),
    ]);
  }

  Widget _broken(MobileScannerException e) {
    final denied = e.errorCode == MobileScannerErrorCode.permissionDenied;
    return ColoredBox(
      color: Colors.black,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 68, 24, 16),
          child: Column(children: [
            Expanded(
              child: Center(
                child: SingleChildScrollView(
                  child: Column(spacing: 16, children: [
                    const CircleAvatar(
                        radius: 44,
                        backgroundColor: Color(0xFF1D1D1D),
                        foregroundColor: Colors.white,
                        child: Icon(Icons.no_photography_outlined, size: 40)),
                    Text(denied ? 'The camera is off for Grooly' : 'The camera didn’t start',
                        textAlign: TextAlign.center, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
                    Text(
                      denied
                          ? 'Allow it in Android settings, under Apps › Grooly › Permissions, or type the address instead.'
                          : 'Go back and try again, or type the address instead.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 15, height: 1.45, color: Color(0xFFB3B3B3)),
                    ),
                  ]),
                ),
              ),
            ),
            SizedBox(
              width: double.infinity,
              child: FilledButton(onPressed: () => context.pop(''), child: const Text('Type the address instead')),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Darkens everything but the square, and marks its corners.
class _Window extends CustomPainter {
  _Window(this.hole, this.colour);
  final Rect hole;
  final Color colour;

  @override
  void paint(Canvas canvas, Size size) {
    const r = 30.0, arm = 44.0;
    final shape = RRect.fromRectAndRadius(hole, const Radius.circular(r));
    canvas.drawPath(
        Path()
          ..fillType = PathFillType.evenOdd
          ..addRect(Offset.zero & size)
          ..addRRect(shape),
        Paint()..color = const Color(0xB3000000));
    canvas.drawRRect(
        shape,
        Paint()
          ..style = PaintingStyle.stroke
          ..color = const Color(0x47FFFFFF));
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round
      ..color = colour;
    for (final (corner, x, y) in [
      (hole.topLeft, 1.0, 1.0),
      (hole.topRight, -1.0, 1.0),
      (hole.bottomLeft, 1.0, -1.0),
      (hole.bottomRight, -1.0, -1.0),
    ]) {
      canvas.drawPath(
          Path()
            ..moveTo(corner.dx, corner.dy + y * arm)
            ..lineTo(corner.dx, corner.dy + y * r)
            ..arcToPoint(Offset(corner.dx + x * r, corner.dy), radius: const Radius.circular(r), clockwise: x * y > 0)
            ..lineTo(corner.dx + x * arm, corner.dy),
          line);
    }
  }

  @override
  bool shouldRepaint(_Window old) => old.hole != hole || old.colour != colour;
}
