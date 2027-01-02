import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../api/abs_client.dart';
import '../app.dart';
import '../data/auto_downloads.dart';
import '../data/downloads.dart';
import '../data/library_store.dart';
import '../data/settings.dart';
import '../data/stats.dart';
import '../player/player_controller.dart';
import 'format.dart';
import 'stats_page.dart';
import 'theme.dart';
import 'web_links.dart';
import 'widgets.dart';

class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key});
  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  late final Future<ListeningStats> _stats = context
      .read<LibraryStore>()
      .stats();

  static String _rewindNote(RewindAfterPause r) {
    if (r == RewindAfterPause.off) {
      return 'Books resume exactly where you stopped.';
    }
    String after(Duration d) =>
        '${(rewindAfterPause(d) * r.factor).round()} seconds';
    return 'Goes back ${after(const Duration(minutes: 5))} after five minutes, '
        '${after(const Duration(hours: 1))} after an hour and '
        '${after(const Duration(days: 1))} after a day.';
  }

  Future<void> _signOut() async {
    final model = context.read<AppModel>();
    final count = context.read<Downloads>().books.length;
    final yes = await showDialog<bool>(
      context: context,
      useRootNavigator: true,
      builder: (context) => AlertDialog(
        title: const Text('Sign out?'),
        content: Text(
          count == 0 ? 'Your progress stays on the server.' : 'Your progress stays on the server. Downloaded books are removed from this device.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Stay signed in'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Sign out'),
          ),
        ],
      ),
    );
    if (yes ?? false) await model.signOut();
  }

  @override
  Widget build(BuildContext context) {
    final account = context.read<AbsClient>().account;
    final store = context.watch<LibraryStore>();
    final settings = context.watch<Settings>();
    final downloads = context.watch<Downloads>();
    final text = Theme.of(context).textTheme;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.only(bottom: 32),
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(8, 4, 8, 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: BackButton(),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: gutter),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(account.username, style: text.headlineLarge),
                  Text(
                    Uri.parse(account.server).authority,
                    style: text.bodyLarge?.copyWith(color: AppColors.muted),
                  ),
                  const SizedBox(height: 20),
                  FutureBuilder(
                    future: _stats,
                    builder: (_, snap) {
                      final s = snap.data;
                      String show(double Function(ListeningStats) f) =>
                          s == null ? '–' : formatLength(f(s));
                      final now = DateTime.now();
                      return Column(
                        children: [
                          StatRow('Listened today', show((s) => s.onDay(now))),
                          StatRow(
                            'Last 7 days',
                            show(
                              (s) => s.week(now).fold(0, (t, d) => t + d.$2),
                            ),
                          ),
                          StatRow('All time', show((s) => s.total)),
                        ],
                      );
                    },
                  ),
                ],
              ),
            ),
            ListTile(
              contentPadding: const EdgeInsets.only(left: gutter, right: 14),
              title: const Text('More about your listening'),
              trailing: const Icon(
                Icons.chevron_right_rounded,
                color: AppColors.muted,
              ),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const StatsPage()),
              ),
            ),
            const _Section('Listening'),
            _Choice(
              title: 'Skip back',
              value: settings.skipBack,
              options: {
                for (final s in const [5, 10, 15, 30, 60]) s: '$s seconds',
              },
              onChanged: settings.setSkipBack,
            ),
            _Choice(
              title: 'Skip forward',
              value: settings.skipForward,
              options: {
                for (final s in const [10, 15, 30, 45, 60]) s: '$s seconds',
              },
              onChanged: settings.setSkipForward,
            ),
            _Choice(
              title: 'Speed for new books',
              value: settings.defaultSpeed,
              options: {
                for (final s in const [1.0, 1.1, 1.25, 1.5, 1.75, 2.0])
                  s: formatSpeed(s),
              },
              onChanged: settings.setDefaultSpeed,
            ),
            _Choice(
              title: 'Rewind after a pause',
              value: settings.rewind,
              options: {for (final r in RewindAfterPause.values) r: r.label},
              onChanged: settings.setRewind,
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: gutter),
              child: Text(
                _rewindNote(settings.rewind),
                style: text.bodySmall?.copyWith(color: AppColors.muted),
              ),
            ),
            const _Section('Accidental touches'),
            _Switch(
              'Screen off in a pocket',
              'While a book is open, the screen goes dark when something covers the top of the phone.',
              settings.pocketGuard,
              settings.setPocketGuard,
            ),
            _Switch(
              'Drag the bar on the lock screen',
              'Off, so the lock screen shows your progress but a touch there can only play, pause or skip a few seconds.',
              settings.lockScreenSeek,
              settings.setLockScreenSeek,
            ),
            const _Section('Books'),
            if (store.libraries.length > 1)
              _Choice(
                title: 'Library',
                value: store.libraryId,
                options: {for (final l in store.libraries) l.id: l.name},
                onChanged: (id) => store.selectLibrary(id!),
              ),
            _Switch(
              'Download the next in a series',
              'Over Wi-Fi only, when less than ${AutoDownloads.ahead.inHours} hours of a book are left.',
              settings.downloadNext,
              settings.setDownloadNext,
            ),
            _Switch(
              'Remove finished downloads',
              'A day after you finish a book. It stays on the server.',
              settings.removeFinished,
              settings.setRemoveFinished,
            ),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: gutter),
              title: const Text('Downloads on this device'),
              trailing: Text(
                downloads.books.isEmpty
                    ? 'None'
                    : '${downloads.books.length}, ${formatSize(downloads.totalBytes)}',
                style: text.bodyMedium?.copyWith(color: AppColors.muted),
              ),
            ),
            const _Section('About'),
            for (final (title, page) in [
              ('Help', helpPage),
              ('Privacy policy', privacyPage),
            ])
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: gutter),
                title: Text(title),
                trailing: const Icon(
                  Icons.open_in_new_rounded,
                  size: 20,
                  color: AppColors.muted,
                ),
                onTap: () => openWebPage(context, page),
              ),
            const SizedBox(height: 16),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: _signOut,
                  child: const Text('Sign out'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section(this.title);
  final String title;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(gutter, 28, gutter, 4),
    child: Text(title, style: Theme.of(context).textTheme.titleMedium),
  );
}

class _Switch extends StatelessWidget {
  const _Switch(this.title, this.detail, this.value, this.onChanged);
  final String title;
  final String detail;
  final bool value;
  final void Function(bool) onChanged;
  @override
  Widget build(BuildContext context) => SwitchListTile(
    contentPadding: const EdgeInsets.symmetric(horizontal: gutter),
    title: Text(title),
    subtitle: Text(detail, style: const TextStyle(color: AppColors.muted)),
    value: value,
    onChanged: onChanged,
  );
}

class _Choice<T> extends StatelessWidget {
  const _Choice({
    required this.title,
    required this.value,
    required this.options,
    required this.onChanged,
  });
  final String title;
  final T value;
  final Map<T, String> options;
  final void Function(T) onChanged;

  @override
  Widget build(BuildContext context) => PopupMenuButton<T>(
    tooltip: title,
    initialValue: value,
    onSelected: onChanged,
    position: PopupMenuPosition.under,
    itemBuilder: (_) => [
      for (final e in options.entries)
        PopupMenuItem(value: e.key, child: Text(e.value)),
    ],
    child: ListTile(
      contentPadding: const EdgeInsets.only(left: gutter, right: 14),
      title: Text(title),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            options[value] ?? '$value',
            style: const TextStyle(fontSize: 15, color: AppColors.muted),
          ),
          const Icon(Icons.expand_more_rounded, color: AppColors.muted),
        ],
      ),
    ),
  );
}
