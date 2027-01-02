import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../api/models.dart';
import '../data/downloads.dart';
import '../data/library_store.dart';
import '../player/player_controller.dart';
import 'format.dart';
import 'group_pages.dart';
import 'theme.dart';
import 'widgets.dart';

class BookPage extends StatefulWidget {
  const BookPage({super.key, required this.book});
  final Book book;
  @override
  State<BookPage> createState() => _BookPageState();
}

class _BookPageState extends State<BookPage> {
  late Book _book = widget.book;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final saved = context.read<Downloads>().bookOf(widget.book.id);
    if (saved != null) _book = saved;
    try {
      final b = await context.read<LibraryStore>().details(widget.book.id);
      if (mounted) {
        setState(() {
          _book = b;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  /// A stray tap in the list must not lose the place in a started book.
  Future<void> _playChapter(int i, bool isHere) async {
    final player = context.read<PlayerController>();
    final p = context.read<LibraryStore>().progressOf(_book.id);
    final chapter = _book.chapters[i];
    if (isHere) return player.open(_book);
    if (player.isCurrent(_book.id) || (p != null && p.inProgress)) {
      final yes = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('Jump to ${chapter.title}?'),
          content: const Text('You leave the place where you stopped.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Stay'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Jump'),
            ),
          ],
        ),
      );
      if (!(yes ?? false)) return;
    }
    await player.open(_book, at: chapter.start);
  }

  void _download() => context.read<Downloads>().download(_book);

  Future<void> _removeDownload() async {
    final downloads = context.read<Downloads>();
    final player = context.read<PlayerController>();
    if (player.isCurrent(_book.id)) {
      showMessage(context, 'Play another book first, then remove this one.');
      return;
    }
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove the download?'),
        content: const Text(
          'You can still stream the book or download it again.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (yes ?? false) await downloads.remove(_book.id);
  }

  Future<void> _setFinished(bool finished) async {
    try {
      await context.read<LibraryStore>().setFinished(_book, finished);
    } catch (e) {
      if (mounted) showMessage(context, messageOf(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<LibraryStore>();
    final player = context.watch<PlayerController>();
    final text = Theme.of(context).textTheme;
    final p = store.progressOf(_book.id);
    final downloadError = context.select<Downloads, String?>(
      (d) => d.errorOf(_book.id),
    );
    final current = player.isCurrent(_book.id);
    final playing = current && player.playing;
    final chapters = _book.chapters;
    final next = store.after(store.byId(_book.id) ?? _book);
    final at = current
        ? player.chapterIndex
        : p != null && p.inProgress
        ? _book.chapterIndexAt(p.currentTime)
        : -1;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.fromLTRB(8, 4, 8, 4),
                    child: BackButton(),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: gutter),
                    child: Row(
                      children: [
                        Cover(_book, size: 148, radius: 12),
                        const SizedBox(width: 18),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _book.title,
                                maxLines: 4,
                                overflow: TextOverflow.ellipsis,
                                style: _book.title.length > 24
                                    ? text.titleLarge
                                    : text.headlineSmall,
                              ),
                              const SizedBox(height: 6),
                              for (final a in _book.author.split(', '))
                                if (a.isNotEmpty)
                                  _Link(a, () => openAuthor(context, a)),
                              const SizedBox(height: 10),
                              Text(
                                [
                                  formatLength(_book.duration),
                                  if (p != null && p.isFinished)
                                    'finished'
                                  else if (p != null && p.currentTime > 0)
                                    '${(p.fraction * 100).round()}% done',
                                ].join(', '),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(gutter, 20, gutter, 0),
                    child: Row(
                      spacing: 10,
                      children: [
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: () =>
                                playing ? player.pause() : player.open(_book),
                            icon: Icon(
                              playing
                                  ? Icons.pause_rounded
                                  : Icons.play_arrow_rounded,
                            ),
                            label: Text(
                              playing
                                  ? 'Pause'
                                  : p != null && p.inProgress
                                  ? 'Resume'
                                  : 'Play',
                            ),
                          ),
                        ),
                        _DownloadButton(
                          book: _book,
                          onDownload: _book.hasDetails ? _download : null,
                          onRemove: _removeDownload,
                        ),
                        PopupMenuButton<bool>(
                          tooltip: 'More',
                          onSelected: _setFinished,
                          itemBuilder: (_) => [
                            if (p == null || !p.isFinished)
                              const PopupMenuItem(
                                value: true,
                                child: Text('Mark as finished'),
                              )
                            else
                              const PopupMenuItem(
                                value: false,
                                child: Text('Mark as not finished'),
                              ),
                          ],
                          child: const _RoundIcon(Icons.more_horiz_rounded),
                        ),
                      ],
                    ),
                  ),
                  if (downloadError != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(gutter, 14, gutter, 0),
                      child: Text(
                        downloadError,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                  if (context.select<Downloads, bool>(
                    (d) =>
                        d.isByItself(_book.id) &&
                        d.progressOf(_book.id) != null,
                  ))
                    Padding(
                      padding: const EdgeInsets.fromLTRB(gutter, 14, gutter, 0),
                      child: Text(
                        'Next in your series, so it downloads by itself over Wi-Fi.',
                        style: text.bodyMedium?.copyWith(
                          color: AppColors.muted,
                        ),
                      ),
                    ),
                  if (next != null && (p?.isFinished ?? false))
                    Padding(
                      padding: const EdgeInsets.fromLTRB(gutter, 12, gutter, 0),
                      child: NextInSeriesButton(next),
                    ),
                  if (_book.description.isNotEmpty)
                    _Description(_book.description),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(gutter, 16, gutter, 0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 4,
                      children: [
                        if (_book.narrator.isNotEmpty)
                          _Fact('Read by', _book.narrator),
                        if (_book.series.isNotEmpty)
                          for (final s in _book.series)
                            _Link(
                              s.replaceFirst(' #', ', book '),
                              () => openSeries(context, parseSeries(s).$1),
                            ),
                      ],
                    ),
                  ),
                  if (chapters.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(gutter, 18, gutter, 4),
                      child: Text('Chapters', style: text.titleMedium),
                    )
                  else if (_error != null)
                    EmptyNote(messageOf(_error!))
                  else
                    const Padding(
                      padding: EdgeInsets.all(40),
                      child: Center(child: CircularProgressIndicator()),
                    ),
                ],
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.only(bottom: 24),
              sliver: SliverList.builder(
                itemCount: chapters.length,
                itemBuilder: (context, i) => ListTile(
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: gutter,
                  ),
                  selected: i == at,
                  selectedColor: AppColors.accent,
                  title: Text(
                    chapters[i].title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontWeight: i == at ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                  trailing: Text(
                    formatClock(chapters[i].duration),
                    style: TextStyle(
                      fontSize: 14,
                      color: i == at ? AppColors.accent : AppColors.muted,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  onTap: () => _playChapter(i, i == at),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A name that leads to its own page.
class _Link extends StatelessWidget {
  const _Link(this.label, this.onTap);
  final String label;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                label,
                style: Theme.of(context).textTheme.bodyLarge
                    ?.copyWith(color: AppColors.muted),
              ),
            ),
            const Icon(
              Icons.chevron_right_rounded,
              size: 20,
              color: AppColors.muted,
            ),
          ],
        ),
      ),
    ),
  );
}

class _Fact extends StatelessWidget {
  const _Fact(this.label, this.value);
  final String label;
  final String value;
  @override
  Widget build(BuildContext context) => Text.rich(
    TextSpan(
      children: [
        TextSpan(
          text: '$label ',
          style: const TextStyle(color: AppColors.muted),
        ),
        TextSpan(text: value),
      ],
    ),
  );
}

class _Description extends StatefulWidget {
  const _Description(this.text);
  final String text;
  @override
  State<_Description> createState() => _DescriptionState();
}

class _DescriptionState extends State<_Description> {
  bool _open = false;
  @override
  Widget build(BuildContext context) => InkWell(
    onTap: () => setState(() => _open = !_open),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(gutter, 18, gutter, 4),
      child: Text(
        widget.text,
        maxLines: _open ? null : 4,
        overflow: _open ? null : TextOverflow.ellipsis,
        style: const TextStyle(color: Color(0xFFCFD1D8)),
      ),
    ),
  );
}

class _RoundIcon extends StatelessWidget {
  const _RoundIcon(this.icon, {this.color});
  final IconData icon;
  final Color? color;
  @override
  Widget build(BuildContext context) => Container(
    width: 52,
    height: 52,
    decoration: const BoxDecoration(
      color: AppColors.surface,
      shape: BoxShape.circle,
    ),
    child: Icon(icon, color: color ?? AppColors.text),
  );
}

class _DownloadButton extends StatelessWidget {
  const _DownloadButton({
    required this.book,
    required this.onDownload,
    required this.onRemove,
  });
  final Book book;
  final VoidCallback? onDownload;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final downloads = context.watch<Downloads>();
    final running = downloads.progressOf(book.id);
    final done = downloads.isDownloaded(book.id);
    return Tooltip(
      message: running != null
          ? 'Cancel download, ${(running * 100).round()}% done'
          : done
          ? 'Remove download'
          : 'Download, ${formatSize(book.size)}',
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: running != null
            ? () => downloads.remove(book.id)
            : done
            ? onRemove
            : onDownload,
        child: running == null
            ? _RoundIcon(
                done ? Icons.download_done_rounded : Icons.download_rounded,
                color: done ? AppColors.accent : null,
              )
            : Stack(
                alignment: Alignment.center,
                children: [
                  const _RoundIcon(Icons.close_rounded),
                  SizedBox.square(
                    dimension: 48,
                    child: CircularProgressIndicator(
                      value: running,
                      strokeWidth: 3,
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}
