import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../api/models.dart';
import '../data/library_store.dart';
import 'theme.dart';
import 'widgets.dart';

/// Books where every word typed appears in the title, author, narrator or
/// series. Titles that start with the search come first.
List<Book> searchBooks(List<Book> books, String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return const [];
  final words = q.split(RegExp(r'\s+'));
  final found = books.where((b) {
    final text =
        '${b.title} ${b.subtitle} ${b.author} ${b.narrator} ${b.series.join(' ')}'
            .toLowerCase();
    return words.every(text.contains);
  }).toList();
  int rank(Book b) {
    final t = b.title.toLowerCase();
    return t.startsWith(q)
        ? 0
        : t.contains(q)
        ? 1
        : 2;
  }

  return found..sort((a, b) {
    final c = rank(a).compareTo(rank(b));
    return c != 0 ? c : a.title.compareTo(b.title);
  });
}

class SearchPage extends StatefulWidget {
  const SearchPage({super.key});
  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  final _query = TextEditingController();

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final results = searchBooks(
      context.watch<LibraryStore>().books,
      _query.text,
    );
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            const TabHeader('Search'),
            Padding(
              padding: const EdgeInsets.fromLTRB(gutter, 14, gutter, 8),
              child: TextField(
                controller: _query,
                onChanged: (_) => setState(() {}),
                autocorrect: false,
                textInputAction: TextInputAction.search,
                decoration: InputDecoration(
                  hintText: 'Title, author, narrator or series',
                  prefixIcon: const Icon(Icons.search_rounded),
                  suffixIcon: _query.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Clear search',
                          onPressed: () => setState(_query.clear),
                          icon: const Icon(Icons.close_rounded),
                        ),
                ),
              ),
            ),
            Expanded(
              child: _query.text.trim().isNotEmpty && results.isEmpty
                  ? const Align(
                      alignment: Alignment.topLeft,
                      child: EmptyNote('No books match that search.'),
                    )
                  : ListView.builder(
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      itemCount: results.length,
                      itemBuilder: (_, i) =>
                          BookRow(results[i], showAuthor: true),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
