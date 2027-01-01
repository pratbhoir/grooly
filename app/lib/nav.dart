import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'core/api.dart';
import 'core/app.dart';
import 'core/home.dart';
import 'core/models.dart';
import 'core/requests.dart';
import 'core/session.dart';
import 'core/theme.dart';
import 'downloads/shelf.dart';
import 'screens/album.dart';
import 'screens/artist.dart';
import 'screens/automatic.dart';
import 'screens/checks.dart';
import 'screens/connect.dart';
import 'screens/scan_code.dart';
import 'screens/folder.dart';
import 'screens/history.dart';
import 'screens/home.dart';
import 'screens/library.dart';
import 'screens/listening.dart';
import 'screens/lyrics.dart';
import 'screens/phone.dart';
import 'screens/playing.dart';
import 'screens/playlist.dart';
import 'screens/queue.dart';
import 'screens/request.dart';
import 'screens/requests.dart';
import 'screens/search.dart';
import 'screens/settings.dart';
import 'screens/song_details.dart';
import 'screens/sound.dart';
import 'widgets/common.dart';
import 'widgets/mini.dart';
import 'widgets/requests.dart';

const _tabs = ['home', 'search', 'library'];
var _tab = 0;

/// Opens a page inside the tab that is showing, so each tab keeps its own history.
void openPage(BuildContext context, String page, {Map<String, String>? query, bool fromPlayer = false}) {
  final router = GoRouter.of(context);
  if (fromPlayer) {
    while (router.state.uri.path.startsWith('/playing')) {
      router.pop();
    }
  }
  router.push(Uri(path: '/${_tabs[_tab]}/$page', queryParameters: query).toString());
}

void openAlbum(BuildContext context, String id, {bool fromPlayer = false}) =>
    id.startsWith(phoneMark)
        ? _openPhone(context, 'album', id, fromPlayer)
        : openPage(context, 'album/$id', fromPlayer: fromPlayer);
void openArtist(BuildContext context, String id, {bool fromPlayer = false}) =>
    id.startsWith(phoneMark)
        ? _openPhone(context, 'artist', id, fromPlayer)
        : openPage(context, 'artist/$id', fromPlayer: fromPlayer);
void openFolder(BuildContext context, String path, {bool fromPlayer = false}) =>
    openPage(context, 'folder', query: {'path': path}, fromPlayer: fromPlayer);

void openSongDetails(BuildContext context, String id, {bool fromPlayer = false}) =>
    openPage(context, 'details/$id', fromPlayer: fromPlayer);

void _openPhone(BuildContext context, String kind, String id, bool fromPlayer) =>
    openPage(context, 'phone', query: {'kind': kind, 'id': id}, fromPlayer: fromPlayer);
void openPhoneFolder(BuildContext context, String path, {bool fromPlayer = false}) =>
    _openPhone(context, 'folder', path, fromPlayer);

void openPlaylist(BuildContext context, String id, {bool fromPlayer = false}) =>
    openPage(context, id == favouritesList ? 'favourites' : 'playlist/${Uri.encodeComponent(id)}', fromPlayer: fromPlayer);

/// Opens one request for music. With [review] the owner chooses songs at once.
void openRequest(BuildContext context, String id, {bool review = false, bool fromPlayer = false}) =>
    openPage(context, 'request/$id', query: review ? const {'review': '1'} : null, fromPlayer: fromPlayer);

GoRouter buildRouter(App app) {
  final root = GlobalKey<NavigatorState>();

  List<RouteBase> pages() => [
        GoRoute(path: 'album/:id', builder: (_, s) => AlbumScreen(s.pathParameters['id']!)),
        GoRoute(path: 'artist/:id', builder: (_, s) => ArtistScreen(s.pathParameters['id']!)),
        GoRoute(path: 'details/:id', builder: (_, s) => SongDetailsScreen(s.pathParameters['id']!)),
        GoRoute(path: 'folder', builder: (_, s) => FolderScreen(s.uri.queryParameters['path'] ?? '')),
        GoRoute(path: 'playlist/:id', builder: (_, s) => PlaylistScreen(s.pathParameters['id']!)),
        GoRoute(
          path: 'phone',
          builder: (_, s) => PhoneListScreen(
            kind: s.uri.queryParameters['kind'] ?? 'folder',
            id: s.uri.queryParameters['id'] ?? '',
          ),
        ),
        GoRoute(path: 'history', builder: (_, _) => const HistoryScreen()),
        GoRoute(path: 'listening', builder: (_, _) => const ListeningScreen()),
        GoRoute(path: 'requests', builder: (_, s) => RequestsScreen(text: s.uri.queryParameters['text'] ?? '', turn: s.uri.queryParameters['turn'] ?? '')),
        GoRoute(
          path: 'request/:id',
          builder: (_, s) => RequestScreen(s.pathParameters['id']!, review: s.uri.queryParameters['review'] == '1'),
        ),
        GoRoute(path: 'kept/:kind', builder: (_, s) => KeptScreen(ShelfKind.values.asNameMap()[s.pathParameters['kind']] ?? ShelfKind.top)),
        GoRoute(path: 'favourites', builder: (_, _) => const FavouritesScreen()),
      ];

  Page<void> rising(GoRouterState s, Widget child) => CustomTransitionPage<void>(
        key: s.pageKey,
        opaque: false,
        transitionDuration: const Duration(milliseconds: 320),
        reverseTransitionDuration: const Duration(milliseconds: 260),
        transitionsBuilder: (context, a, _, child) => MediaQuery.disableAnimationsOf(context)
            ? FadeTransition(opacity: a, child: child)
            : SlideTransition(
                position: Tween(begin: const Offset(0, 1), end: Offset.zero)
                    .animate(CurvedAnimation(parent: a, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic)),
                child: child,
              ),
        child: child,
      );

  return GoRouter(
    navigatorKey: root,
    initialLocation: '/home',
    refreshListenable: app.session,
    redirect: (_, s) {
      final signedIn = app.session.value != null;
      final connecting = s.uri.path.startsWith('/connect');
      // An expired sign-in still leaves downloads usable, so only a phone with
      // nothing on it is sent to Connect.
      if (!signedIn && !connecting && app.downloads.value.songs.isEmpty && app.shelf.value.songs.isEmpty) return '/connect';
      if (signedIn && connecting) return '/home';
      return null;
    },
    routes: [
      GoRoute(
        path: '/connect',
        builder: (_, _) => const ConnectScreen(),
        routes: [GoRoute(path: 'scan', builder: (_, _) => const ScanScreen())],
      ),
      StatefulShellRoute.indexedStack(
        builder: (_, _, shell) => Shell(shell),
        branches: [
          StatefulShellBranch(routes: [GoRoute(path: '/home', builder: (_, _) => const HomeScreen(), routes: pages())]),
          StatefulShellBranch(routes: [GoRoute(path: '/search', builder: (_, _) => const SearchScreen(), routes: pages())]),
          StatefulShellBranch(routes: [GoRoute(path: '/library', builder: (_, _) => const LibraryScreen(), routes: pages())]),
        ],
      ),
      GoRoute(
        path: '/playing',
        parentNavigatorKey: root,
        pageBuilder: (_, s) => rising(s, const PlayingScreen()),
        routes: [
          GoRoute(path: 'lyrics', parentNavigatorKey: root, pageBuilder: (_, s) => rising(s, const LyricsScreen())),
          GoRoute(path: 'queue', parentNavigatorKey: root, pageBuilder: (_, s) => rising(s, const QueueScreen())),
        ],
      ),
      GoRoute(
        path: '/settings',
        parentNavigatorKey: root,
        builder: (_, _) => const SettingsScreen(),
        routes: [
          GoRoute(path: 'checks', parentNavigatorKey: root, builder: (_, _) => const ChecksScreen()),
          GoRoute(path: 'playback', parentNavigatorKey: root, builder: (_, _) => const PlaybackScreen()),
          GoRoute(path: 'automatic', parentNavigatorKey: root, builder: (_, _) => const AutomaticScreen()),
          GoRoute(path: 'quality', parentNavigatorKey: root, builder: (_, _) => const QualityScreen()),
        ],
      ),
    ],
  );
}

/// The mini player and the three tabs, below every library page.
class Shell extends ConsumerStatefulWidget {
  const Shell(this.shell, {super.key});
  final StatefulNavigationShell shell;
  @override
  ConsumerState<Shell> createState() => _ShellState();
}

class _ShellState extends ConsumerState<Shell> {
  final _news = <StreamSubscription<String>>[];
  late final App _app = ref.read(appProvider);

  @override
  void initState() {
    super.initState();
    // Said wherever the listener is by then.
    final app = _app;
    for (final s in [app.scan.news, app.player.castNews]) {
      _news.add(s.listen((s) => mounted ? say(context, s) : null));
    }
    app.shared.addListener(_link);
    _link();
    app.session.addListener(_signedIn);
    _hear();
    _listen = Timer.periodic(const Duration(minutes: 1), (_) => _hear());
  }

  late final Timer _listen;

  /// The sign-in whose server has no news of requests: an older one, or a guest's.
  Session? _silent;

  void _signedIn() => unawaited(_hear());

  /// Tells what became of the listener's requests, wherever they are in the app.
  Future<void> _hear() async {
    final app = _app, s = app.session.value;
    final seen = WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed;
    if (s == null) app.waiting.value = 0;
    if (s == null || identical(s, _silent) || !app.reachable.value || seen != AppLifecycleState.resumed) return;
    app.api.waitingWishes().then((n) => identical(s, app.session.value) ? app.waiting.value = n : null).ignore();
    final List<WishNews> news;
    try {
      news = await app.api.wishNews();
    } on ServerSaid catch (e) {
      if (const [403, 404, 405].contains(e.status)) _silent = s;
      return;
    } on Exception {
      return;
    }
    if (!mounted || news.isEmpty) return;
    ref.invalidate(wishesProvider);
    app.lists.value++;
    if (news.length > 2) {
      say(context, '${news.length} requests have news', action: 'Open', onAction: () => _go('requests'));
    } else {
      say(context, news.map((n) => n.words).join('\n'),
          action: 'Open', onAction: () => _go(news.length == 1 ? 'request/${news.single.id}' : 'requests'));
    }
  }

  void _go(String page) {
    if (mounted) openPage(context, page, fromPlayer: true);
  }

  var _shares = 0;

  /// A link from another app opens the page that asks for music.
  void _link() {
    final app = _app;
    if (app.shared.value == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final text = app.shared.use();
      if (text == null || !mounted) return;
      context.go(Uri(path: '/home/requests', queryParameters: {'text': text, 'turn': '${++_shares}'}).toString());
    });
  }

  @override
  void dispose() {
    _app.shared.removeListener(_link);
    _app.session.removeListener(_signedIn);
    _listen.cancel();
    for (final s in _news) {
      s.cancel();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final shell = widget.shell;
    _tab = shell.currentIndex;
    final some = ref.watch(nowProvider.select((n) => n.track != null)), waiting = ref.watch(waitingProvider);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: barStyle,
      child: Scaffold(
        body: shell,
        bottomNavigationBar: ColoredBox(
          color: Shade.bar,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            AnimatedSize(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOut,
              alignment: Alignment.topCenter,
              child: some ? const MiniPlayer() : const SizedBox(width: double.infinity),
            ),
            SafeArea(
              top: false,
              child: Row(children: [
                _Tab(shell, 0, 'Home', Icons.home_outlined, Icons.home_rounded),
                _Tab(shell, 1, 'Search', Icons.search_rounded, Icons.search_rounded),
                _Tab(shell, 2, 'Library', Icons.library_music_outlined, Icons.library_music_rounded, waiting: waiting),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

class _Tab extends ConsumerWidget {
  const _Tab(this.shell, this.index, this.label, this.icon, this.active, {this.waiting = 0});
  final StatefulNavigationShell shell;
  final int index;
  final String label;
  final IconData icon, active;

  /// Requests in it that wait for the owner.
  final int waiting;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final on = shell.currentIndex == index;
    final colour = on ? Shade.text : const Color(0xFFC4C4C4);
    return Expanded(
      child: Semantics(
        button: true,
        selected: on,
        child: InkResponse(
          // Tapping the open tab again returns to its first page. A list open in the
          // library is not a page of its own, so it is closed here too.
          onTap: () {
            if (on && index == 2) ref.read(libraryFilterProvider.notifier).set(null);
            shell.goBranch(index, initialLocation: on);
          },
          radius: 48,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 7),
            child: Column(mainAxisSize: MainAxisSize.min, spacing: 3, children: [
              Stack(clipBehavior: Clip.none, children: [
                Icon(on ? active : icon, size: 25, color: colour),
                if (waiting > 0) PositionedDirectional(start: 14, top: -5, child: WaitingCount(waiting)),
              ]),
              Text(
                label,
                textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.4),
                style: TextStyle(
                  fontSize: 12,
                  height: 14 / 12,
                  color: colour,
                  fontWeight: on ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
