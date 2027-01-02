import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../api/abs_client.dart';
import '../app.dart';
import 'library_page.dart';
import 'listening_page.dart';
import 'login_page.dart';
import 'mini_player.dart';
import 'search_page.dart';
import 'theme.dart';

class AudiobooksApp extends StatelessWidget {
  const AudiobooksApp({super.key, required this.model});
  final AppModel model;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: model,
    builder: (context, _) {
      final s = model.session;
      final app = MaterialApp(
        // A new account starts from a clean set of screens.
        key: ValueKey(s),
        title: 'Audiobooks',
        debugShowCheckedModeBanner: false,
        theme: appTheme(),
        home: AnnotatedRegion(
          value: SystemUiOverlayStyle.light,
          child: s == null ? const LoginPage() : const Shell(),
        ),
      );
      return MultiProvider(
        key: ValueKey(s),
        providers: [
          ChangeNotifierProvider.value(value: model),
          ChangeNotifierProvider.value(value: model.settings),
          if (s != null) ...[
            Provider<AbsClient>.value(value: s.client),
            ChangeNotifierProvider.value(value: s.library),
            ChangeNotifierProvider.value(value: s.downloads),
            ChangeNotifierProvider.value(value: s.player),
          ],
        ],
        child: app,
      );
    },
  );
}

/// The three tabs, each with its own back history, over the mini player.
class Shell extends StatefulWidget {
  const Shell({super.key});
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> with WidgetsBindingObserver {
  final _navs = List.generate(3, (_) => GlobalKey<NavigatorState>());
  int _tab = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final s = context.read<AppModel>().session;
    if (s == null) return;
    if (state == AppLifecycleState.resumed) {
      unawaited(s.sync.flush().whenComplete(s.library.refresh));
      unawaited(s.downloads.resume());
    } else if (state == AppLifecycleState.paused) {
      unawaited(s.sync.flush());
    }
  }

  void _select(int i) {
    // Tapping the open tab goes back to its first screen.
    if (i == _tab) _navs[i].currentState?.popUntil((r) => r.isFirst);
    setState(() => _tab = i);
  }

  @override
  Widget build(BuildContext context) {
    final needsSignIn = context.select<AppModel, bool>((m) => m.needsSignIn);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await _navs[_tab].currentState!.maybePop()) return;
        if (_tab != 0) return setState(() => _tab = 0);
        await SystemNavigator.pop();
      },
      child: Scaffold(
        body: Column(
          children: [
            if (needsSignIn) const _SignInAgain(),
            Expanded(
              child: IndexedStack(
                index: _tab,
                children: [
                  for (final (i, page) in const [
                    ListeningPage(),
                    LibraryPage(),
                    SearchPage(),
                  ].indexed)
                    HeroControllerScope.none(
                      child: Navigator(
                        key: _navs[i],
                        onGenerateRoute: (_) =>
                            MaterialPageRoute<void>(builder: (_) => page),
                      ),
                    ),
                ],
              ),
            ),
            const MiniPlayer(),
          ],
        ),
        bottomNavigationBar: NavigationBarTheme(
          data: NavigationBarThemeData(
            backgroundColor: AppColors.ground,
            indicatorColor: Colors.transparent,
            height: 64,
            iconTheme: WidgetStateProperty.resolveWith(
              (s) => IconThemeData(color: _color(s)),
            ),
            labelTextStyle: WidgetStateProperty.resolveWith(
              (s) => TextStyle(
                fontFamily: 'Albert Sans',
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: _color(s),
              ),
            ),
          ),
          child: NavigationBar(
            selectedIndex: _tab,
            onDestinationSelected: _select,
            destinations: const [
              NavigationDestination(
                icon: Icon(Icons.headphones_rounded),
                label: 'Listening',
              ),
              NavigationDestination(
                icon: Icon(Icons.auto_stories_rounded),
                label: 'Library',
              ),
              NavigationDestination(
                icon: Icon(Icons.search_rounded),
                label: 'Search',
              ),
            ],
          ),
        ),
      ),
    );
  }

  static Color _color(Set<WidgetState> s) =>
      s.contains(WidgetState.selected) ? AppColors.accent : AppColors.muted;
}

class _SignInAgain extends StatelessWidget {
  const _SignInAgain();

  @override
  Widget build(BuildContext context) => Material(
    color: AppColors.raised,
    child: SafeArea(
      bottom: false,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: gutter),
        child: Row(
          children: [
            const Expanded(child: Text('The server signed you out.')),
            TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const LoginPage(again: true),
                ),
              ),
              child: const Text('Sign in'),
            ),
          ],
        ),
      ),
    ),
  );
}
