// Who is signed in and whether their server answers, in one row at the top of Settings.
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/session.dart';
import '../core/theme.dart';
import 'common.dart';

const _card = Color(0xFF181818), _green = Color(0xFF7EE29A), _amber = Color(0xFFFFCA6B);

class ServerCard extends StatefulWidget {
  const ServerCard({
    super.key,
    required this.session,
    required this.reachable,
    required this.retry,
    required this.signIn,
    required this.signOut,
  });
  final Session? session;
  final bool reachable;
  final Future<bool> Function() retry;
  final VoidCallback signIn, signOut;

  @override
  State<ServerCard> createState() => _ServerCardState();
}

class _ServerCardState extends State<ServerCard> {
  var _trying = false;

  Future<void> _retry() async {
    setState(() => _trying = true);
    final yes = await widget.retry();
    if (!mounted) return;
    setState(() => _trying = false);
    if (!yes) say(context, 'Still can\'t reach your server');
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.session;
    final colour = widget.reachable ? _green : _amber;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
      child: Material(
        color: _card,
        borderRadius: BorderRadius.circular(16),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 72),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 4, 8),
            child: Row(spacing: 12, children: [
              ExcludeSemantics(child: _face(s, colour)),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, spacing: 2, children: [
                  Text(s?.user ?? 'Not signed in',
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                  if (s == null)
                    const Text('Your downloads still play', style: TextStyle(fontSize: 13, color: Shade.soft))
                  else
                    _line(context, s, colour),
                ]),
              ),
              if (s == null)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: FilledButton(
                    style: FilledButton.styleFrom(minimumSize: const Size(0, 40), padding: const EdgeInsets.symmetric(horizontal: 18)),
                    onPressed: widget.signIn,
                    child: const Text('Sign in'),
                  ),
                )
              else ...[
                if (!widget.reachable)
                  IconButton(
                    tooltip: 'Try again',
                    onPressed: _trying ? null : _retry,
                    icon: _trying
                        ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.sync_rounded),
                  ),
                _menu(context, s),
              ],
            ]),
          ),
        ),
      ),
    );
  }

  /// The person's initial, with a dot for the server.
  Widget _face(Session? s, Color colour) => SizedBox.square(
        dimension: 44,
        child: s == null
            ? const CircleAvatar(backgroundColor: Shade.raised, foregroundColor: Shade.text, child: Icon(Icons.dns_outlined))
            : Stack(clipBehavior: Clip.none, children: [
                Container(
                  alignment: Alignment.center,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF6B3D7A), Color(0xFFD2784A)]),
                  ),
                  child: Text(s.user.isEmpty ? '?' : s.user.characters.first.toUpperCase(),
                      textScaler: TextScaler.noScaling, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
                ),
                Positioned(
                  right: -1,
                  bottom: -1,
                  child: Container(
                    width: 13,
                    height: 13,
                    decoration: BoxDecoration(color: colour, shape: BoxShape.circle, border: Border.all(color: _card, width: 2.5)),
                  ),
                ),
              ]),
      );

  Widget _line(BuildContext context, Session s, Color colour) => Text.rich(
        TextSpan(children: [
          TextSpan(text: widget.reachable ? 'Connected' : 'Out of reach', style: TextStyle(color: colour, fontWeight: FontWeight.w500)),
          const TextSpan(text: ' · '),
          if (s.base.startsWith('http://'))
            const WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Padding(
                padding: EdgeInsets.only(right: 4),
                child: Icon(Icons.lock_open_rounded, size: 13, color: Shade.soft, semanticLabel: 'Not encrypted'),
              ),
            ),
          TextSpan(text: s.base.replaceFirst(RegExp(r'^https?://'), '')),
        ]),
        // Large letters get more lines, so the address can still be read.
        maxLines: MediaQuery.textScalerOf(context).scale(10) > 13 ? 3 : 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 13, color: Shade.soft),
      );

  Widget _menu(BuildContext context, Session s) => PopupMenuButton<VoidCallback>(
        tooltip: 'Account options',
        color: Shade.raised,
        position: PopupMenuPosition.under,
        offset: const Offset(0, 10),
        onSelected: (f) => f(),
        itemBuilder: (_) => [
          PopupMenuItem(
            value: () {
              Clipboard.setData(ClipboardData(text: s.base));
              say(context, 'Address copied');
            },
            child: _item('Copy address', s.base, Shade.text),
          ),
          PopupMenuItem(value: widget.signOut, child: _item('Sign out', 'Removes downloaded music. Asks first.', const Color(0xFFFFB4AB))),
        ],
      );

  Widget _item(String title, String more, Color colour) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, spacing: 2, children: [
          Text(title, style: TextStyle(fontSize: 15, color: colour)),
          Text(more, style: const TextStyle(fontSize: 12, color: Shade.soft)),
        ]),
      );
}
