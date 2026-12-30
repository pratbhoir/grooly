import 'dart:convert';

/// A signed-in server. Held in secure storage because it contains the sign-in.
class Session {
  const Session({required this.base, required this.token, required this.user, this.server = ''});
  final String base, token, user;

  /// The name the server gave itself, which stays when its address changes.
  final String server;

  /// The same library as [other], so everything kept on the phone still fits.
  bool sameServer(Session other) => base == other.base || server.isNotEmpty && server == other.server;

  Map<String, String> get headers => {'Authorization': 'Bearer $token'};

  String encode() => jsonEncode({'base': base, 'token': token, 'user': user, 'server': server});

  static Session? decode(String? text) {
    if (text == null) return null;
    try {
      final j = jsonDecode(text) as Map<String, dynamic>;
      return Session(
        base: j['base'] as String,
        // Versions before 1.11 called it "access".
        token: (j['token'] ?? (j['grooly'] == true ? j['access'] : null)) as String,
        user: j['user'] as String,
        server: '${j['server'] ?? ''}',
      );
    } catch (_) {
      return null;
    }
  }
}

/// Turns what a person types into a server address, or null if it cannot be one.
/// "192.168.1.5" becomes "http://192.168.1.5:1971".
String? normalizeAddress(String input) {
  var text = input.trim();
  if (text.isEmpty || text.contains(RegExp(r'\s'))) return null;
  final hadScheme = text.contains('://');
  if (!hadScheme) text = 'http://$text';
  final uri = Uri.tryParse(text);
  if (uri == null || uri.host.isEmpty || (uri.scheme != 'http' && uri.scheme != 'https')) return null;
  // Grooly listens on 1971 unless told otherwise. A full address is used as typed.
  final port = uri.hasPort ? ':${uri.port}' : (hadScheme ? '' : ':1971');
  final host = uri.host.contains(':') ? '[${uri.host}]' : uri.host;
  final path = uri.path.replaceAll(RegExp(r'/+$'), '');
  return '${uri.scheme}://$host$port$path';
}

/// The web client's QR code holds "<address> <code>".
({String base, String code})? parsePairing(String text) {
  final parts = text.trim().split(RegExp(r'\s+'));
  if (parts.length != 2 || !parts.first.contains('://')) return null;
  final base = normalizeAddress(parts.first);
  return base == null ? null : (base: base, code: parts.last);
}

/// True for addresses on a home network, where plain HTTP is normal.
bool isLocalAddress(String base) {
  final host = Uri.tryParse(base)?.host ?? '';
  if (host == 'localhost' || host.endsWith('.local') || host.endsWith('.lan') || host.endsWith('.ts.net')) return true;
  if (host.contains(':')) {
    final h = host.toLowerCase();
    return h == '::1' || h.startsWith('fe80') || h.startsWith('fc') || h.startsWith('fd');
  }
  final n = host.split('.').map(int.tryParse).toList();
  if (n.length != 4 || n.contains(null)) return !host.contains('.');
  final a = n[0]!, b = n[1]!;
  return a == 10 || a == 127 || (a == 192 && b == 168) || (a == 172 && b >= 16 && b <= 31) ||
      (a == 100 && b >= 64 && b <= 127) || (a == 169 && b == 254);
}
