import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../core/app.dart';
import '../core/session.dart';
import '../core/theme.dart';
import '../core/tint.dart';

class ConnectScreen extends ConsumerStatefulWidget {
  const ConnectScreen({super.key});
  @override
  ConsumerState<ConnectScreen> createState() => _ConnectScreenState();
}

class _ConnectScreenState extends ConsumerState<ConnectScreen> {
  final _address = TextEditingController();
  final _user = TextEditingController();
  final _password = TextEditingController();
  var _typing = false, _busy = false, _hidden = true;
  String? _error;

  @override
  void dispose() {
    _address.dispose();
    _user.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _try(Future<Session> Function() sign) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final s = await sign();
      await ref.read(appProvider).signIn(s);
      TextInput.finishAutofillContext();
    } on Exception catch (e) {
      if (mounted) setState(() => _error = '$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _scan() async {
    final text = await context.push<String>('/connect/scan');
    if (text == null || !mounted) return;
    final p = parsePairing(text);
    if (p == null) {
      setState(() => _error = 'That isn\'t a code from your server. Open your server in a browser, then Settings, Devices, Show code.');
      return;
    }
    if (Uri.parse(p.base).host case 'localhost' || '127.0.0.1') {
      // The code repeats the address in the browser, which only works on that computer.
      setState(() {
        _typing = true;
        _error = 'The code points to "localhost", which only works on the computer itself. Open the web client '
            'by the computer\'s network address and show the code again, or type the address here.';
      });
      return;
    }
    await _try(() => ref.read(appProvider).api.pair(p.base, p.code));
  }

  Future<void> _login() async {
    final base = normalizeAddress(_address.text);
    if (base == null) return setState(() => _error = 'Type an address such as 192.168.1.20');
    if (_user.text.trim().isEmpty || _password.text.isEmpty) {
      return setState(() => _error = 'Type your user name and password');
    }
    FocusScope.of(context).unfocus();
    await _try(() => ref.read(appProvider).api.login(_address.text, _user.text.trim(), _password.text));
  }

  @override
  Widget build(BuildContext context) {
    final base = normalizeAddress(_address.text);
    final open = base != null && base.startsWith('http://') && !isLocalAddress(base);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: barStyle,
      child: Scaffold(
        body: DecoratedBox(
          decoration: const Fade(Tint(Color(0xFF3A2150), Color(0xFF8E4630)), reach: .7),
          child: SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(24, 24, 24, 24),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 440),
                  child: AutofillGroup(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      const Align(alignment: Alignment.centerLeft, child: Icon(Icons.graphic_eq_rounded, size: 52)),
                      const SizedBox(height: 28),
                      const Text('Your music,\nfrom your own server',
                          style: TextStyle(fontSize: 32, height: 1.18, fontWeight: FontWeight.w700, letterSpacing: -.4)),
                      const SizedBox(height: 14),
                      const Text(
                        'Open your server in a browser, go to Settings, then Devices, and scan the code it shows.',
                        style: TextStyle(fontSize: 16, height: 1.45, color: Color(0xFFD0D0D0)),
                      ),
                      const SizedBox(height: 28),
                      if (_error != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 18),
                          child: Semantics(
                            liveRegion: true,
                            child: DecoratedBox(
                              decoration: BoxDecoration(color: Shade.chip, borderRadius: BorderRadius.circular(12)),
                              child: Padding(
                                padding: const EdgeInsets.all(14),
                                child: Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 12, children: [
                                  const Icon(Icons.info_outline_rounded, size: 21),
                                  Expanded(child: Text(_error!, style: const TextStyle(fontSize: 15, height: 1.4))),
                                ]),
                              ),
                            ),
                          ),
                        ),
                      if (!_typing) ...[
                        FilledButton.icon(
                          onPressed: _busy ? null : _scan,
                          icon: const Icon(Icons.qr_code_scanner_rounded, size: 22),
                          label: Text(_busy ? 'Connecting' : 'Scan code'),
                        ),
                        const SizedBox(height: 12),
                        FilledButton(
                          onPressed: _busy ? null : () => setState(() => _typing = true),
                          style: FilledButton.styleFrom(
                            backgroundColor: const Color(0x1FFFFFFF),
                            foregroundColor: Shade.text,
                          ),
                          child: const Text('Type the address'),
                        ),
                      ] else ...[
                        TextField(
                          controller: _address,
                          onChanged: (_) => setState(() {}),
                          keyboardType: TextInputType.url,
                          textInputAction: TextInputAction.next,
                          autocorrect: false,
                          enableSuggestions: false,
                          decoration: const InputDecoration(labelText: 'Server address', hintText: '192.168.1.20'),
                        ),
                        if (open)
                          const Padding(
                            padding: EdgeInsets.fromLTRB(4, 8, 4, 0),
                            child: Text(
                              'This address isn\'t on your home network and isn\'t encrypted, so others could read '
                              'your password. Use https:// if your server supports it.',
                              style: TextStyle(fontSize: 14, height: 1.4, color: Color(0xFFFFD9A8)),
                            ),
                          ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _user,
                          textInputAction: TextInputAction.next,
                          autocorrect: false,
                          autofillHints: const [AutofillHints.username],
                          decoration: const InputDecoration(labelText: 'User name'),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _password,
                          obscureText: _hidden,
                          onSubmitted: (_) => _login(),
                          autofillHints: const [AutofillHints.password],
                          decoration: InputDecoration(
                            labelText: 'Password',
                            suffixIcon: IconButton(
                              onPressed: () => setState(() => _hidden = !_hidden),
                              tooltip: _hidden ? 'Show password' : 'Hide password',
                              icon: Icon(_hidden ? Icons.visibility_outlined : Icons.visibility_off_outlined),
                            ),
                          ),
                        ),
                        const SizedBox(height: 20),
                        FilledButton(onPressed: _busy ? null : _login, child: Text(_busy ? 'Connecting' : 'Connect')),
                        const SizedBox(height: 8),
                        TextButton(
                          onPressed: _busy ? null : () => setState(() => _typing = false),
                          child: const Text('Scan a code instead'),
                        ),
                      ],
                    ]),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class ScanScreen extends StatefulWidget {
  const ScanScreen({super.key});
  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> {
  final _camera = MobileScannerController(formats: const [BarcodeFormat.qrCode]);
  var _done = false;

  @override
  void dispose() {
    _camera.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Stack(fit: StackFit.expand, children: [
          MobileScanner(
            controller: _camera,
            onDetect: (c) {
              final text = c.barcodes.firstOrNull?.rawValue;
              if (text == null || _done) return;
              _done = true;
              HapticFeedback.mediumImpact();
              context.pop(text);
            },
            errorBuilder: (context, e) => Center(
              child: Padding(
                padding: const EdgeInsets.all(36),
                child: Text(
                  e.errorCode == MobileScannerErrorCode.permissionDenied
                      ? 'Allow the camera in Android settings to scan the code, or go back and type the address.'
                      : 'The camera didn\'t start. Go back and type the address instead.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 16, height: 1.45),
                ),
              ),
            ),
          ),
          IgnorePointer(
            child: Center(
              child: Container(
                width: 250,
                height: 250,
                decoration: BoxDecoration(
                  border: Border.all(color: Colors.white, width: 3),
                  borderRadius: BorderRadius.circular(28),
                ),
              ),
            ),
          ),
          SafeArea(
            child: Align(
              alignment: Alignment.topLeft,
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: IconButton.filled(
                  style: IconButton.styleFrom(backgroundColor: Colors.black54, foregroundColor: Colors.white),
                  onPressed: () => context.pop(),
                  tooltip: 'Back',
                  icon: const Icon(Icons.arrow_back_rounded),
                ),
              ),
            ),
          ),
        ]),
      );
}
