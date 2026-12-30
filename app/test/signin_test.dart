// The scan screen with a pretend camera, and the server card in Settings. Pictures go to build/screens.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:grooly/main.dart';
import 'package:grooly/widgets/server_card.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import 'harness.dart';

/// A patterned picture, a code that can be "seen" on demand, and a camera that can be refused.
class PretendCamera extends MobileScannerPlatform {
  final codes = StreamController<BarcodeCapture?>.broadcast();
  final torch = StreamController<TorchState>.broadcast();
  var lit = false, refused = false;

  void see(String text) => codes.add(BarcodeCapture(barcodes: [Barcode(rawValue: text)]));

  @override
  Stream<BarcodeCapture?> get barcodesStream => codes.stream;
  @override
  Stream<TorchState> get torchStateStream => torch.stream;
  @override
  Stream<double> get zoomScaleStateStream => const Stream.empty();
  @override
  Future<MobileScannerViewAttributes> start(StartOptions o) async {
    if (refused) throw const MobileScannerException(errorCode: MobileScannerErrorCode.permissionDenied);
    lit = false;
    return const MobileScannerViewAttributes(
        cameraDirection: CameraFacing.back, currentTorchMode: TorchState.off, size: Size(1080, 1920));
  }

  @override
  Widget buildCameraView() => const DecoratedBox(
        decoration: BoxDecoration(gradient: LinearGradient(colors: [Color(0xFFF0E8D8), Color(0xFF8A86A0), Color(0xFFF0B48C)])),
        child: SizedBox.expand(),
      );
  @override
  Future<void> toggleTorch() async => torch.add((lit = !lit) ? TorchState.on : TorchState.off);
  @override
  Future<void> updateScanWindow(Rect? window) async {}
  @override
  Future<void> stop() async {}
  @override
  Future<void> pause() async {}
  @override
  Future<void> dispose() async {}
}

void main() {
  final h = Harness(1994)..hooks();
  testWidgets(
    'scanning, and the server card',
    (tester) => h.run(tester, () async {
      final camera = PretendCamera();
      MobileScannerPlatform.instance = camera;
      await tester.pumpWidget(RepaintBoundary(key: h.key, child: const Starter()));
      await h.until(find.text('Scan code'), 'Connect');
      await h.size(390, 844);
      Future<void> open() async {
        await h.press(find.text('Scan code'), 'scan button');
        await h.until(find.byTooltip('Back'), 'the scan screen');
        await h.wait(900);
      }

      await open();
      await h.until(find.text('Put the code inside the square'), 'the guide');
      await h.shot('s1-scan');
      await h.press(find.byTooltip('Torch on'), 'torch');
      expect(camera.lit, isTrue);
      expect(find.byTooltip('Torch off'), findsOneWidget);

      camera.see('https://example.com/some/page');
      await h.until(find.text('That isn’t a Grooly code'), 'wrong code');
      await h.shot('s2-wrong');
      await h.wait(3400);
      expect(find.text('Put the code inside the square'), findsOneWidget);

      await h.size(360, 640, text: 2);
      await h.shot('s3-scan-large');
      await h.size(390, 844);

      // A good code shows that it was found and closes. This one points at localhost, which the
      // first page explains, so nothing has to answer it.
      camera.see('http://127.0.0.1:1 abc');
      await h.until(find.text('Code found'), 'found');
      await h.shot('s4-found', 50);
      await h.until(find.textContaining('only works on the computer'), 'back on the first page');
      await h.press(find.text('Scan a code instead'), 'back to scanning');

      await open();
      await h.press(find.text('Type the address instead'), 'type instead');
      await h.until(find.text('Scan a code instead'), 'the address form');
      await h.press(find.text('Scan a code instead'), 'back to scanning');

      camera.refused = true;
      await open();
      await h.until(find.text('The camera is off for Grooly'), 'refused');
      await h.shot('s5-refused');
      expect(find.byTooltip('Torch on'), findsNothing);
      await h.press(find.byTooltip('Back'), 'back');

      final app = await h.signIn();
      GoRouter.of(tester.element(find.text('Jump back in'))).push('/settings');
      await h.until(find.byTooltip('Account options'), 'the card');
      await h.shot('s6-settings');
      expect(find.byTooltip('Try again'), findsNothing);

      app.reachable.value = false;
      await h.wait(600);
      await h.shot('s7-away');
      await h.press(find.byTooltip('Try again'), 'try again');
      await h.wait(1500);
      expect(app.reachable.value, isTrue);
      expect(find.byTooltip('Try again'), findsNothing);

      await h.press(find.byTooltip('Account options'), 'menu');
      await h.shot('s8-menu');
      await h.press(find.text('Sign out'), 'sign out');
      await h.until(find.text('Sign out?'), 'it asks first');
      await h.press(find.text('Stay'), 'stay');

      await h.size(360, 640, text: 2);
      await h.shot('s9-settings-large');
      await h.size(390, 844);
      await h.press(find.byTooltip('Account options'), 'menu');
      await h.press(find.text('Sign out'), 'sign out');
      await h.press(find.widgetWithText(TextButton, 'Sign out'), 'confirm');
      await h.wait(1500);
      await h.shot('s10-signed-out');
      // Settings only shows signed out when the phone holds downloads, so the card is drawn alone here.
      var asked = false;
      await tester.pumpWidget(RepaintBoundary(
        key: h.key,
        child: MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: ServerCard(
                session: null, reachable: false, retry: () async => false, signIn: () => asked = true, signOut: () {}),
          ),
        ),
      ));
      await h.shot('s11-signed-out-card');
      await h.press(find.text('Sign in'), 'sign in');
      expect(asked, isTrue);
    }),
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
