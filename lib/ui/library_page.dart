import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../api/models.dart';
import '../data/downloads.dart';
import '../data/library_store.dart';
import 'theme.dart';
import 'widgets.dart';

enum _View { books, series, authors, downloaded }

enum _Sort {
  played('Recently played'),
  added('Recently added'),
  title('Title'),
  author('Author'),
  length('Length');

  const _Sort(this.label);
  final String label;
}

class LibraryPage extends StatefulWidget {
  const LibraryPage({super.key});
  @override
  State<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends State<LibraryPage> {
  _View _view = _View.books;
  _Sort _sort = _Sort.played;

  List<Book> _sorted(LibraryStore store) {
    int byTitle(Book a, Book b) =>
        a.title.toLowerCase().compareTo(b.title.toLowerCase());
    int played(Book b) => store.progressOf(b.id)?.lastUpdate ?? 0;
    return [...store.books]..sort((a, b) {
      final c = switch (_sort) {
        _Sort.played => played(b).compareTo(played(a)),
        _Sort.added => b.addedAt.compareTo(a.addedAt),
        _Sort.title => 0,
        _Sort.author => a.author.toLowerCase().compareTo(
          b.author.toLowerCase(),
        ),
        _Sort.length => a.duration.compareTo(b.duration),
      };
      return c != 0 ? c : byTitle(a, b);
    });
  }

  @override
  Widget build(BuildContext context) {
    final store = context.watch<LibraryStore>();
    final downloads = context.watch<Downloads>();
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          onRefresh: store.refresh,
          child: CustomScrollView(
            slivers: [
              const SliverToBoxAdapter(child: TabHeader('Library')),
              const SliverToBoxAdapter(child: StatusBanner()),
              SliverToBoxAdapter(child: _chips()),
              ...switch (_view) {
                _View.books => [
                  SliverToBoxAdapter(child: _sortRow(store.books.length)),
                  BookGrid(_sorted(store)),
                ],
                _View.downloaded => [
                  if (downloads.books.isEmpty)
                    const SliverToBoxAdapter(
                      child: EmptyNote(
                        'Download a book from its page to listen without a connection.',
                      ),
                    )
                  else ...[
                    const SliverToBoxAdapter(child: SizedBox(height: 16)),
                    BookGrid(downloads.books),
                  ],
                ],
                _View.series => [
                  _groups(
                    groupBySeries(store.books),
                    'None of these books are in a series.',
                  ),
                ],
                _View.authors => [
                  _groups(groupByAuthor(store.books), 'No authors yet.'),
                ],
              },
            ],
          ),
        ),
      ),
    );
  }

  Widget _chips() => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    padding: const EdgeInsets.fromLTRB(gutter, 14, gutter, 0),
    child: Row(
      spacing: 8,
      children: [
        for (final (v, label) in const [
          (_View.books, 'Books'),
          (_View.series, 'Series'),
          (_View.authors, 'Authors'),
          (_View.downloaded, 'Downloaded'),
        ])
          Semantics(
            selected: v == _view,
            child: TextButton(
              onPressed: () => setState(() => _view = v),
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 44),
                padding: const EdgeInsets.symmetric(horizontal: 16),
                backgroundColor: v == _view
                    ? AppColors.text
                    : AppColors.surface,
                foregroundColor: v == _view ? AppColors.ground : AppColors.text,
              ),
              child: Text(label),
            ),
          ),
      ],
    ),
  );

  Widget _sortRow(int count) => Padding(
    padding: const EdgeInsets.fromLTRB(gutter, 8, 8, 0),
    child: Row(
      children: [
        Expanded(
          child: Text(
            count == 1 ? '1 book' : '$count books',
            style: const TextStyle(color: AppColors.muted),
          ),
        ),
        PopupMenuButton<_Sort>(
          tooltip: 'Sort books',
          initialValue: _sort,
          onSelected: (s) => setState(() => _sort = s),
          itemBuilder: (_) => [
            for (final s in _Sort.values)
              PopupMenuItem(value: s, child: Text(s.label)),
          ],
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Text(
                  _sort.label,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                const Icon(Icons.expand_more_rounded, size: 20),
              ],
            ),
          ),
        ),
      ],
    ),
  );

  Widget _groups(Map<String, List<Book>> groups, String empty) {
    if (groups.isEmpty) return SliverToBoxAdapter(child: EmptyNote(empty));
    final names = groups.keys.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return SliverPadding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      sliver: SliverList.builder(
        itemCount: names.length,
        itemBuilder: (context, i) {
          final books = groups[names[i]]!;
          return ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: gutter),
            minTileHeight: 72,
            leading: Cover(books.first, size: 52, radius: 6),
            title: Text(names[i], maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(
              books.length == 1 ? '1 book' : '${books.length} books',
              style: const TextStyle(color: AppColors.muted),
            ),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => GroupPage(title: names[i], books: books),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Books by series name, each in reading order.
Map<String, List<Book>> groupBySeries(List<Book> books) {
  final groups = <String, List<(double, Book)>>{};
  for (final b in books) {
    for (final s in b.series) {
      final (name, number) = parseSeries(s);
      (groups[name] ??= []).add((number ?? double.infinity, b));
    }
  }
  return {
    for (final MapEntry(:key, :value) in groups.entries)
      key: [
        for (final (_, b) in value..sort((a, b) => a.$1.compareTo(b.$1))) b,
      ],
  };
}

Map<String, List<Book>> groupByAuthor(List<Book> books) {
  final groups = <String, List<Book>>{};
  for (final b in books) {
    for (final a in b.author.split(', ')) {
      if (a.isNotEmpty) (groups[a] ??= []).add(b);
    }
  }
  return groups;
}

class GroupPage extends StatelessWidget {
  const GroupPage({super.key, required this.title, required this.books});
  final String title;
  final List<Book> books;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      bottom: false,
      child: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, gutter, 12),
              child: Row(
                children: [
                  const BackButton(),
                  Expanded(
                    child: Text(
                      title,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                ],
              ),
            ),
          ),
          BookGrid(books),
        ],
      ),
    ),
  );
}
