import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../api/models.dart';
import '../data/library_store.dart';
import '../player/player_controller.dart';
import 'format.dart';
import 'player_page.dart';
import 'theme.dart';
import 'widgets.dart';

/// The first screen: one tap back into the current book.
class ListeningPage extends StatelessWidget {
  const ListeningPage({super.key});

  @override
  Widget build(BuildContext context) {
    final store = context.watch<LibraryStore>();
    final started = store.inProgress;
    final next = store.nextUp.take(3).toList();
    final fresh = store.recentlyAdded.take(20).toList();
    final heading = Theme.of(context).textTheme.titleMedium;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          onRefresh: store.refresh,
          child: ListView(
            padding: const EdgeInsets.only(bottom: 24),
            children: [
              const TabHeader('Listening'),
              const StatusBanner(),
              if (started.isNotEmpty) ...[
                _ResumeCard(started.first),
                if (started.length > 1) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(gutter, 24, gutter, 4),
                    child: Text('Also in progress', style: heading),
                  ),
                  for (final b in started.skip(1).take(6)) BookRow(b),
                ],
              ] else if (!store.loadedOnce && store.loading)
                const Padding(
                  padding: EdgeInsets.only(top: 120),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (store.books.isEmpty && store.loadedOnce)
                const EmptyNote(
                  'This library has no audiobooks yet. Add some on your server, then pull down to refresh.',
                )
              else if (store.books.isNotEmpty)
                const EmptyNote(
                  'Nothing started yet. Books you play show up here.',
                ),
              if (next.isNotEmpty) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(gutter, 24, gutter, 4),
                  child: Text('Next in your series', style: heading),
                ),
                for (final b in next)
                  BookRow(
                    b,
                    number: b.numberIn(parseSeries(b.series.first).$1),
                  ),
              ],
              if (fresh.isNotEmpty) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(gutter, 18, gutter, 10),
                  child: Text('New in your library', style: heading),
                ),
                SizedBox(
                  height: 112,
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: gutter),
                    itemCount: fresh.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 12),
                    itemBuilder: (context, i) => GestureDetector(
                      onTap: () => openBook(context, fresh[i]),
                      child: Cover(fresh[i], size: 112),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ResumeCard extends StatelessWidget {
  const _ResumeCard(this.book);
  final Book book;

  @override
  Widget build(BuildContext context) {
    final store = context.watch<LibraryStore>();
    final player = context.watch<PlayerController>();
    final text = Theme.of(context).textTheme;
    final p = store.progressOf(book.id)!;
    final current = player.isCurrent(book.id);
    final playing = current && player.playing;
    final chapter = current ? player.chapter?.title : null;
    return Container(
      margin: const EdgeInsets.fromLTRB(gutter, 18, gutter, 0),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        children: [
          InkWell(
            onTap: () => openBook(context, book),
            child: Row(
              children: [
                Cover(book, size: 128, radius: 10),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        book.title,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: text.titleLarge,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        book.author,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: text.bodyMedium?.copyWith(
                          color: AppColors.muted,
                        ),
                      ),
                      if (chapter != null) ...[
                        const SizedBox(height: 10),
                        Text(
                          chapter,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          ProgressLine(p.fraction),
          const SizedBox(height: 14),
          FilledButton.icon(
            onPressed: () {
              if (playing) {
                showPlayer(context);
              } else {
                player.open(book);
              }
            },
            icon: Icon(
              playing ? Icons.graphic_eq_rounded : Icons.play_arrow_rounded,
            ),
            label: Text(
              playing
                  ? 'Now playing'
                  : current && player.loading
                  ? 'Opening'
                  : 'Resume, ${formatLength(p.remaining)} left',
            ),
          ),
        ],
      ),
    );
  }
}
