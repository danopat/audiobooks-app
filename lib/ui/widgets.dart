import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../api/abs_client.dart';
import '../api/models.dart';
import '../data/downloads.dart';
import '../data/library_store.dart';
import '../player/player_controller.dart';
import 'book_page.dart';
import 'format.dart';
import 'profile_page.dart';
import 'theme.dart';

void showMessage(BuildContext context, String text) =>
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));

String messageOf(Object e) => e is OfflineException || e is ApiException
    ? '$e'
    : 'Something went wrong. Try again.';

void openBook(BuildContext context, Book b) =>
    Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => BookPage(book: b)));

/// A book's cover, or its title on a color of its own when it has none.
class Cover extends StatelessWidget {
  const Cover(this.book, {super.key, required this.size, this.radius = 8});
  final Book book;
  final double size;
  final double radius;

  static const _colors = [
    Color(0xFF1F5C73),
    Color(0xFF7A1F2B),
    Color(0xFF3F6B4B),
    Color(0xFF4B4A8A),
    Color(0xFF8A4B1F),
    Color(0xFF6B3A6B),
    Color(0xFF2F6B6B),
  ];

  @override
  Widget build(BuildContext context) {
    final seed = book.title.codeUnits.fold(0, (a, c) => (a * 31 + c) % 9973);
    final plain = Container(
      color: _colors[seed % _colors.length],
      padding: EdgeInsets.all(size * .08),
      alignment: Alignment.topLeft,
      child: Text(
        book.title,
        maxLines: 4,
        overflow: TextOverflow.ellipsis,
        textScaler: TextScaler.noScaling,
        style: TextStyle(
          fontSize: size * .125,
          height: 1.1,
          fontWeight: FontWeight.w700,
          color: Colors.white,
        ),
      ),
    );
    return Semantics(
      image: true,
      label: 'Cover of ${book.title}',
      excludeSemantics: true,
      child: SizedBox.square(
        dimension: size,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(radius),
          child: book.hasCover
              ? CachedNetworkImage(
                  imageUrl: '${context.read<AbsClient>().coverUrl(book)}',
                  memCacheWidth: (size * MediaQuery.devicePixelRatioOf(context))
                      .round(),
                  fit: BoxFit.cover,
                  fadeInDuration: const Duration(milliseconds: 150),
                  placeholder: (_, _) =>
                      const ColoredBox(color: AppColors.surface),
                  errorWidget: (_, _, _) => plain,
                )
              : plain,
        ),
      ),
    );
  }
}

class ProgressLine extends StatelessWidget {
  const ProgressLine(this.fraction, {super.key});
  final double fraction;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(2),
    child: LinearProgressIndicator(
      value: fraction,
      minHeight: 4,
      color: AppColors.accent,
      backgroundColor: AppColors.track,
    ),
  );
}

/// The title at the top of each tab, with the way to stats and settings.
class TabHeader extends StatelessWidget {
  const TabHeader(this.title, {super.key});
  final String title;

  @override
  Widget build(BuildContext context) {
    final name = context.read<AbsClient>().account.username;
    return Padding(
      padding: const EdgeInsets.fromLTRB(gutter, 12, gutter, 0),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                title,
                style: Theme.of(context).textTheme.headlineLarge,
              ),
            ),
          ),
          IconButton(
            tooltip: 'Stats and settings',
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const ProfilePage()),
            ),
            style: IconButton.styleFrom(
              backgroundColor: AppColors.surface,
              fixedSize: const Size.square(44),
            ),
            icon: Text(
              name.isEmpty ? '?' : name.characters.first.toUpperCase(),
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
        ],
      ),
    );
  }
}

/// Shown above lists when the server is out of reach.
class StatusBanner extends StatelessWidget {
  const StatusBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final store = context.watch<LibraryStore>();
    final text = store.offline
        ? 'Offline. Downloaded books still play.'
        : store.error;
    if (text == null) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.fromLTRB(gutter, 14, gutter, 0),
      padding: const EdgeInsets.only(left: 14, right: 4),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          const Icon(Icons.cloud_off_rounded, size: 20, color: AppColors.muted),
          const SizedBox(width: 10),
          Expanded(child: Text(text)),
          TextButton(
            onPressed: store.loading ? null : store.refresh,
            child: const Text('Try again'),
          ),
        ],
      ),
    );
  }
}

/// A round play or pause button for one book.
class PlayBookButton extends StatelessWidget {
  const PlayBookButton(this.book, {super.key, this.accent = false});
  final Book book;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final player = context.watch<PlayerController>();
    final current = player.isCurrent(book.id);
    final playing = current && player.playing;
    return IconButton(
      tooltip: '${playing ? 'Pause' : 'Play'} ${book.title}',
      onPressed: () => current && playing ? player.pause() : player.open(book),
      style: IconButton.styleFrom(
        fixedSize: const Size.square(44),
        backgroundColor: accent ? AppColors.accent : AppColors.surface,
        foregroundColor: accent ? AppColors.onAccent : AppColors.text,
      ),
      icon: current && player.loading
          ? SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(
                strokeWidth: 2.5,
                color: accent ? AppColors.onAccent : AppColors.text,
              ),
            )
          : Icon(playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
    );
  }
}

/// One line under a title: time left, finished, or who wrote it.
String bookStatus(LibraryStore store, Book b) {
  final p = store.progressOf(b.id);
  if (p == null) return b.author;
  if (p.isFinished) return 'Finished';
  return p.currentTime > 0 ? '${formatLength(p.remaining)} left' : b.author;
}

class BookRow extends StatelessWidget {
  const BookRow(this.book, {super.key, this.showAuthor = false, this.number});
  final Book book;

  /// Its place in the series being shown.
  final String? number;
  final bool showAuthor;

  String _status(LibraryStore store) {
    final status = bookStatus(store, book);
    // In a series the author is already known; the length says more.
    return number != null && status == book.author
        ? formatLength(book.duration)
        : status;
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<LibraryStore>();
    final p = store.progressOf(book.id);
    return InkWell(
      onTap: () => openBook(context, book),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: gutter, vertical: 8),
        child: Row(
          children: [
            Cover(book, size: 56, radius: 6),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    book.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    [
                      if (number != null) 'Book $number',
                      showAuthor ? book.author : _status(store),
                    ].join(', '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: AppColors.muted),
                  ),
                  if (p != null && p.inProgress) ...[
                    const SizedBox(height: 8),
                    ProgressLine(p.fraction),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 14),
            PlayBookButton(book),
          ],
        ),
      ),
    );
  }
}

/// The button that leads from a finished book to the next in its series.
class NextInSeriesButton extends StatelessWidget {
  const NextInSeriesButton(this.next, {super.key});
  final Book next;

  @override
  Widget build(BuildContext context) => FilledButton.icon(
    onPressed: () => context.read<PlayerController>().open(next),
    icon: const Icon(Icons.skip_next_rounded),
    label: Text(
      'Next: ${next.title}',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    ),
  );
}

/// After a jump, the way back to where the listener was.
class ReturnButton extends StatelessWidget {
  const ReturnButton({super.key});

  @override
  Widget build(BuildContext context) {
    final player = context.watch<PlayerController>();
    final place = player.returnTo;
    if (place == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Material(
        color: AppColors.raised,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: Row(
          children: [
            Expanded(
              child: TextButton.icon(
                onPressed: () => player.goBackTo(place),
                style: TextButton.styleFrom(
                  minimumSize: const Size(0, 48),
                  alignment: Alignment.centerLeft,
                ),
                icon: const Icon(Icons.undo_rounded),
                label: Text(
                  'Go back to ${formatClock(place)}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            IconButton(
              tooltip: 'Stay here',
              onPressed: player.dismissReturn,
              icon: const Icon(Icons.close_rounded, size: 20),
            ),
          ],
        ),
      ),
    );
  }
}

class BookGrid extends StatelessWidget {
  const BookGrid(this.books, {super.key});
  final List<Book> books;

  @override
  Widget build(BuildContext context) {
    final store = context.watch<LibraryStore>();
    final downloads = context.watch<Downloads>();
    final text = Theme.of(context).textTheme;
    final lines = MediaQuery.textScalerOf(context).scale(36);
    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(gutter, 4, gutter, 24),
      sliver: SliverLayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.crossAxisExtent;
          final columns = (width / 110).floor().clamp(2, 10);
          final size = (width - 12 * (columns - 1)) / columns;
          return SliverGrid.builder(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              crossAxisSpacing: 12,
              mainAxisSpacing: 18,
              mainAxisExtent: size + 8 + lines + 4,
            ),
            itemCount: books.length,
            itemBuilder: (context, i) {
              final b = books[i];
              return InkWell(
                onTap: () => openBook(context, b),
                borderRadius: BorderRadius.circular(8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Cover(b, size: size),
                    const SizedBox(height: 8),
                    Text(
                      b.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodySmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Row(
                      children: [
                        if (downloads.isDownloaded(b.id)) ...[
                          const Icon(
                            Icons.download_done_rounded,
                            size: 14,
                            color: AppColors.accent,
                            semanticLabel: 'Downloaded',
                          ),
                          const SizedBox(width: 3),
                        ],
                        Expanded(
                          child: Text(
                            bookStatus(store, b),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: text.bodySmall?.copyWith(
                              fontSize: 13,
                              color: AppColors.muted,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class EmptyNote extends StatelessWidget {
  const EmptyNote(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(gutter, 40, gutter, 40),
    child: Text(
      text,
      style: Theme.of(context).textTheme.bodyLarge
          ?.copyWith(color: AppColors.muted),
    ),
  );
}

/// A fact and its value on one line.
class StatRow extends StatelessWidget {
  const StatRow(this.label, this.value, {super.key});
  final String label;
  final String value;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Row(
      children: [
        Expanded(
          child: Text(label, maxLines: 2, overflow: TextOverflow.ellipsis),
        ),
        const SizedBox(width: 12),
        Text(value, style: Theme.of(context).textTheme.titleMedium),
      ],
    ),
  );
}
