import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../api/models.dart';
import '../data/library_store.dart';
import '../player/player_controller.dart';
import 'format.dart';
import 'theme.dart';
import 'widgets.dart';

void openSeries(BuildContext context, String name) =>
    Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => SeriesPage(name)));
void openAuthor(BuildContext context, String name) =>
    Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => AuthorPage(name)));

String _count(int n) => n == 1 ? '1 book' : '$n books';

class _GroupScaffold extends StatelessWidget {
  const _GroupScaffold({
    required this.title,
    required this.facts,
    required this.slivers,
  });
  final String title;
  final String facts;
  final List<Widget> slivers;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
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
                    padding: const EdgeInsets.fromLTRB(gutter, 0, gutter, 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 6,
                      children: [
                        Semantics(
                          header: true,
                          child: Text(title, style: text.headlineSmall),
                        ),
                        Text(
                          facts,
                          style: text.bodyLarge?.copyWith(
                            color: AppColors.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            ...slivers,
            const SliverToBoxAdapter(child: SizedBox(height: 24)),
          ],
        ),
      ),
    );
  }
}

/// A series in reading order, with one button for the book that is next.
class SeriesPage extends StatelessWidget {
  const SeriesPage(this.name, {super.key});
  final String name;

  @override
  Widget build(BuildContext context) {
    final store = context.watch<LibraryStore>();
    final player = context.watch<PlayerController>();
    final books = store.inSeries(name);
    final finished = books
        .where((b) => store.progressOf(b.id)?.isFinished ?? false)
        .length;
    // The one being read, or the first after the last finished one.
    final last = books.lastIndexWhere(
      (b) => store.progressOf(b.id)?.isFinished ?? false,
    );
    final next =
        books
            .where((b) => store.progressOf(b.id)?.inProgress ?? false)
            .firstOrNull ??
        books
            .skip(last + 1)
            .where((b) => !(store.progressOf(b.id)?.isFinished ?? false))
            .firstOrNull;
    final started =
        next != null && (store.progressOf(next.id)?.inProgress ?? false);
    final playing = next != null && player.isCurrent(next.id) && player.playing;
    return _GroupScaffold(
      title: name,
      facts: [
        _count(books.length),
        formatLength(books.fold(0, (a, b) => a + b.duration)),
        if (finished > 0) '$finished finished',
      ].join(', '),
      slivers: [
        if (next != null)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(gutter, 0, gutter, 12),
              child: FilledButton.icon(
                onPressed: () => playing ? player.pause() : player.open(next),
                icon: Icon(
                  playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                ),
                label: Text(
                  '${playing
                      ? 'Pause'
                      : started
                      ? 'Resume'
                      : 'Start'} ${next.title}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ),
        SliverList.builder(
          itemCount: books.length,
          itemBuilder: (_, i) =>
              BookRow(books[i], number: books[i].numberIn(name)),
        ),
      ],
    );
  }
}

/// An author's books: each series in reading order, then the rest.
class AuthorPage extends StatelessWidget {
  const AuthorPage(this.name, {super.key});
  final String name;

  @override
  Widget build(BuildContext context) {
    final store = context.watch<LibraryStore>();
    final books = groupByAuthor(store.books)[name] ?? const <Book>[];
    final series = groupBySeries(books);
    final names = series.keys.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    final others = books.where((b) => b.series.isEmpty).toList()
      ..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    final heading = Theme.of(context).textTheme.titleMedium;
    return _GroupScaffold(
      title: name,
      facts: [
        _count(books.length),
        formatLength(books.fold(0, (a, b) => a + b.duration)),
      ].join(', '),
      slivers: [
        for (final s in names) ...[
          SliverToBoxAdapter(
            child: InkWell(
              onTap: () => openSeries(context, s),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(gutter, 14, 14, 10),
                child: Row(
                  children: [
                    Expanded(child: Text(s, style: heading)),
                    const Icon(
                      Icons.chevron_right_rounded,
                      color: AppColors.muted,
                    ),
                  ],
                ),
              ),
            ),
          ),
          SliverList.builder(
            itemCount: series[s]!.length,
            itemBuilder: (_, i) =>
                BookRow(series[s]![i], number: series[s]![i].numberIn(s)),
          ),
        ],
        if (others.isNotEmpty) ...[
          if (names.isNotEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(gutter, 18, gutter, 6),
                child: Text('Other books', style: heading),
              ),
            ),
          SliverList.builder(
            itemCount: others.length,
            itemBuilder: (_, i) => BookRow(others[i]),
          ),
        ],
      ],
    );
  }
}
