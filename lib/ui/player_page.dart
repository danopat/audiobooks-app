import 'dart:async';
import 'dart:math';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../api/models.dart';
import '../data/history.dart';
import '../data/library_store.dart';
import '../data/settings.dart';
import '../phone/edge_gestures.dart';
import '../player/player_controller.dart';
import 'format.dart';
import 'theme.dart';
import 'widgets.dart';

void showPlayer(BuildContext context) =>
    Navigator.of(context, rootNavigator: true).push(
      PageRouteBuilder<void>(
        fullscreenDialog: true,
        transitionDuration: const Duration(milliseconds: 280),
        pageBuilder: (_, _, _) => const PlayerPage(),
        transitionsBuilder: (context, a, _, child) =>
            MediaQuery.disableAnimationsOf(context)
            ? child
            : SlideTransition(
                position: a.drive(
                  Tween(
                    begin: const Offset(0, 1),
                    end: Offset.zero,
                  ).chain(CurveTween(curve: Curves.easeOutCubic)),
                ),
                child: child,
              ),
      ),
    );

class PlayerPage extends StatelessWidget {
  const PlayerPage({super.key});

  @override
  Widget build(BuildContext context) {
    final player = context.watch<PlayerController>();
    final book = player.book;
    if (book == null) return const Scaffold();
    return Scaffold(
      body: GestureDetector(
        onVerticalDragEnd: (d) {
          if ((d.primaryVelocity ?? 0) > 400) Navigator.of(context).maybePop();
        },
        child: SafeArea(
          child: LayoutBuilder(
            builder: (context, box) {
              final wide = box.maxWidth > box.maxHeight;
              final controls = _Controls(player: player);
              if (wide) {
                return Row(
                  children: [
                    const Align(
                      alignment: Alignment.topLeft,
                      child: _CloseButton(),
                    ),
                    Cover(book, size: box.maxHeight - 48, radius: 16),
                    Expanded(
                      child: Center(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.all(24),
                          child: controls,
                        ),
                      ),
                    ),
                  ],
                );
              }
              // The cover gives way first, so controls stay on small phones.
              final scale = MediaQuery.textScalerOf(context).scale(10) / 10;
              final cover = min(
                min(box.maxWidth - 80, 420.0),
                box.maxHeight - (player.returnTo == null ? 440 : 500) * scale,
              ).clamp(96.0, 420.0);
              return SingleChildScrollView(
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: box.maxHeight),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Align(
                        alignment: Alignment.centerLeft,
                        child: _CloseButton(),
                      ),
                      Cover(book, size: cover, radius: 16),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(24, 20, 24, 16),
                        child: controls,
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _CloseButton extends StatelessWidget {
  const _CloseButton();
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(8),
    child: IconButton(
      tooltip: 'Close player',
      iconSize: 30,
      onPressed: () => Navigator.of(context).maybePop(),
      icon: const Icon(Icons.keyboard_arrow_down_rounded),
    ),
  );
}

class _Controls extends StatelessWidget {
  const _Controls({required this.player});
  final PlayerController player;

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<Settings>();
    final text = Theme.of(context).textTheme;
    final book = player.book!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          book.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: text.headlineSmall,
        ),
        const SizedBox(height: 4),
        ValueListenableBuilder(
          valueListenable: player.position,
          builder: (_, position, _) => Text(
            [
              if (book.author.isNotEmpty) book.author,
              '${formatLength((book.duration - position) / player.speed)} left in book',
            ].join(', '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: text.bodyLarge?.copyWith(color: AppColors.muted),
          ),
        ),
        const SizedBox(height: 18),
        Text(
          player.chapter?.title ?? '',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: text.titleSmall,
        ),
        _ChapterSlider(player: player),
        if (player.error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              player.error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        _NextBook(player: player),
        const ReturnButton(),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            _SkipButton(
              seconds: settings.skipBack,
              forward: false,
              onPressed: player.back,
            ),
            IconButton(
              tooltip: player.playing ? 'Pause' : 'Play',
              onPressed: player.loading ? null : player.toggle,
              iconSize: 48,
              style: IconButton.styleFrom(
                fixedSize: const Size.square(84),
                backgroundColor: AppColors.accent,
                foregroundColor: AppColors.onAccent,
                disabledBackgroundColor: AppColors.accent,
              ),
              icon: player.loading || (player.playing && player.buffering)
                  ? const SizedBox.square(
                      dimension: 32,
                      child: CircularProgressIndicator(
                        color: AppColors.onAccent,
                      ),
                    )
                  : Icon(
                      player.playing
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                    ),
            ),
            _SkipButton(
              seconds: settings.skipForward,
              forward: true,
              onPressed: player.forward,
            ),
          ],
        ),
        const SizedBox(height: 24),
        Row(
          spacing: 6,
          children: [
            _Tool(
              label: 'Speed',
              top: Text(formatSpeed(player.speed), style: text.titleMedium),
              onTap: () => _sheet(context, const _SpeedSheet()),
            ),
            _Tool(
              label: 'Sleep',
              top: player.sleep == null
                  ? const Icon(Icons.bedtime_outlined)
                  : _SleepLeft(player.sleep!),
              onTap: () => _sheet(context, const _SleepSheet()),
            ),
            _Tool(
              label: 'Chapters',
              top: const Icon(Icons.format_list_bulleted_rounded),
              onTap: () => _sheet(context, const _ChaptersSheet()),
            ),
            _Tool(
              label: 'Bookmarks',
              top: const Icon(Icons.bookmark_border_rounded),
              onTap: () => _sheet(context, const _BookmarksSheet()),
            ),
            _Tool(
              label: 'History',
              top: const Icon(Icons.history_rounded),
              onTap: () => _sheet(context, const _HistorySheet()),
            ),
          ],
        ),
      ],
    );
  }

  void _sheet(BuildContext context, Widget child) => showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => child,
  );
}

/// At the end of a book, the next one in its series.
class _NextBook extends StatelessWidget {
  const _NextBook({required this.player});
  final PlayerController player;

  @override
  Widget build(BuildContext context) {
    final store = context.watch<LibraryStore>();
    final book = player.book!;
    if (player.playing || player.position.value < book.duration - 1) {
      return const SizedBox.shrink();
    }
    final next = store.after(store.byId(book.id) ?? book);
    return next == null
        ? const SizedBox.shrink()
        : Padding(
            padding: const EdgeInsets.only(top: 8),
            child: NextInSeriesButton(next),
          );
  }
}

/// Moves within the chapter, where a thumb can land on the right sentence.
class _ChapterSlider extends StatefulWidget {
  const _ChapterSlider({required this.player});
  final PlayerController player;
  @override
  State<_ChapterSlider> createState() => _ChapterSliderState();
}

class _ChapterSliderState extends State<_ChapterSlider> {
  double? _dragging;
  bool _grabbed = false;

  void _drop(Chapter? c, double length) {
    final to = _dragging;
    _grabbed = false;
    if (to == null || c == null) return;
    setState(() => _dragging = null);
    // Stay inside the chapter when dragged to its very end.
    widget.player.seek(c.start + min(to, length - .5));
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: widget.player.position,
    builder: (context, position, _) {
      final c = widget.player.chapter;
      final length = c?.duration ?? 1;
      final at = (_dragging ?? position - (c?.start ?? 0))
          .clamp(0, length)
          .toDouble();
      const style = TextStyle(
        fontSize: 14,
        color: AppColors.muted,
        fontFeatures: [FontFeature.tabularFigures()],
      );
      return Column(
        children: [
          KeepFromBack(
            child: Stack(
              children: [
                SliderTheme(
                  data: const SliderThemeData(
                    trackHeight: 8,
                    activeTrackColor: AppColors.accent,
                    inactiveTrackColor: AppColors.track,
                    thumbColor: AppColors.text,
                    padding: EdgeInsets.symmetric(vertical: 16),
                    trackShape: RoundedRectSliderTrackShape(),
                    thumbShape: RoundSliderThumbShape(enabledThumbRadius: 10),
                  ),
                  child: Slider(
                    // A stray tap on the bar must not move the book.
                    allowedInteraction: SliderInteraction.slideThumb,
                    value: at,
                    max: length,
                    semanticFormatterCallback: (v) =>
                        '${formatClock(v)} of ${formatClock(length)}',
                    onChanged: c == null
                        ? null
                        : (v) => setState(() => _dragging = v),
                    onChangeEnd: (_) => _drop(c, length),
                  ),
                ),
                // Its own handling of the finger, because the slider forgets where
                // a quick drag began and then misses the knob.
                Positioned.fill(
                  child: LayoutBuilder(
                    builder: (_, box) => GestureDetector(
                      excludeFromSemantics: true,
                      behavior: HitTestBehavior.opaque,
                      dragStartBehavior: DragStartBehavior.down,
                      onHorizontalDragDown: (d) => _grabbed =
                          c != null &&
                          (d.localPosition.dx - at / length * box.maxWidth)
                                  .abs() <=
                              36,
                      onHorizontalDragUpdate: (d) {
                        if (!_grabbed) return;
                        setState(
                          () => _dragging =
                              ((_dragging ?? at) +
                                      d.primaryDelta! / box.maxWidth * length)
                                  .clamp(0, length)
                                  .toDouble(),
                        );
                      },
                      onHorizontalDragEnd: (_) => _drop(c, length),
                      onHorizontalDragCancel: () => _grabbed = false,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Row(
            children: [
              Text(formatClock(at), style: style),
              const Spacer(),
              Text('${formatClock(length - at)} left', style: style),
            ],
          ),
        ],
      );
    },
  );
}

class _SkipButton extends StatelessWidget {
  const _SkipButton({
    required this.seconds,
    required this.forward,
    required this.onPressed,
  });
  final int seconds;
  final bool forward;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: '${forward ? 'Forward' : 'Back'} $seconds seconds',
    onPressed: onPressed,
    style: IconButton.styleFrom(fixedSize: const Size.square(64)),
    icon: Stack(
      alignment: Alignment.center,
      children: [
        Transform.flip(
          flipX: forward,
          child: const Icon(
            Icons.replay_rounded,
            size: 48,
            color: AppColors.text,
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 5),
          child: Text(
            '$seconds',
            // The button's own label says it in full.
            semanticsLabel: '',
            textScaler: TextScaler.noScaling,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: AppColors.text,
            ),
          ),
        ),
      ],
    ),
  );
}

class _Tool extends StatelessWidget {
  const _Tool({required this.label, required this.top, required this.onTap});
  final String label;
  final Widget top;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Expanded(
    child: Material(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 2),
          child: Column(
            children: [
              SizedBox(height: 24, child: FittedBox(child: top)),
              const SizedBox(height: 6),
              FittedBox(
                child: Text(
                  label,
                  style: Theme.of(context).textTheme.labelMedium,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _SleepLeft extends StatefulWidget {
  const _SleepLeft(this.timer);
  final SleepTimer timer;
  @override
  State<_SleepLeft> createState() => _SleepLeftState();
}

class _SleepLeftState extends State<_SleepLeft> {
  late final Timer _tick = Timer.periodic(
    const Duration(seconds: 1),
    (_) => setState(() {}),
  );

  @override
  void initState() {
    super.initState();
    _tick;
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => switch (widget.timer) {
    SleepAt(:final time) => Text(
      formatClock(time.difference(DateTime.now()).inSeconds.toDouble()),
      style: Theme.of(context).textTheme.titleMedium
          ?.copyWith(color: AppColors.accent),
    ),
    SleepAtPosition() => const Icon(
      Icons.bedtime_rounded,
      color: AppColors.accent,
      semanticLabel: 'At the end of the chapter',
    ),
  };
}

class _SheetTitle extends StatelessWidget {
  const _SheetTitle(this.title);
  final String title;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
    child: Align(
      alignment: Alignment.centerLeft,
      child: Text(title, style: Theme.of(context).textTheme.titleLarge),
    ),
  );
}

class _SpeedSheet extends StatelessWidget {
  const _SpeedSheet();

  @override
  Widget build(BuildContext context) {
    final player = context.watch<PlayerController>();
    final v = player.speed;
    void set(double s) =>
        player.setSpeed(((s * 20).round() / 20).clamp(.5, 3).toDouble());
    final settings = context.watch<Settings>();
    return SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const _SheetTitle('Speed and sound of this book'),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  tooltip: 'Slower',
                  onPressed: () => set(v - .05),
                  icon: const Icon(Icons.remove_rounded),
                ),
                SizedBox(
                  width: 110,
                  child: Text(
                    formatSpeed(v),
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.headlineLarge,
                  ),
                ),
                IconButton(
                  tooltip: 'Faster',
                  onPressed: () => set(v + .05),
                  icon: const Icon(Icons.add_rounded),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 12, 24, 24),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  for (final s in const [1.0, 1.25, 1.5, 1.75, 2.0])
                    _chip(formatSpeed(s), (v - s).abs() < .01, () => set(s)),
                ],
              ),
            ),
            const Divider(height: 1, color: AppColors.track),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 16, 24, 16),
              child: SizedBox(
                width: double.infinity,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Louder voices',
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final (db, label) in const [
                          (0.0, 'As recorded'),
                          (4.0, 'Louder'),
                          (8.0, 'Much louder'),
                          (12.0, 'Loudest'),
                        ])
                          _chip(
                            label,
                            player.boost == db,
                            () => player.setBoost(db),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            if (player.engine.canShortenPauses)
              SwitchListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                title: const Text('Shorten pauses'),
                subtitle: const Text(
                  'Skips most of the silence between sentences, in all books.',
                  style: TextStyle(color: AppColors.muted),
                ),
                value: settings.shortenPauses,
                onChanged: settings.setShortenPauses,
              ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }
}

Widget _chip(String label, bool on, VoidCallback onTap) => ChoiceChip(
  label: Text(label),
  selected: on,
  showCheckmark: false,
  selectedColor: AppColors.accent,
  backgroundColor: AppColors.raised,
  side: BorderSide.none,
  labelStyle: TextStyle(color: on ? AppColors.onAccent : AppColors.text),
  onSelected: (_) => onTap(),
);

class _SleepSheet extends StatelessWidget {
  const _SleepSheet();

  @override
  Widget build(BuildContext context) {
    final player = context.watch<PlayerController>();
    final settings = context.watch<Settings>();
    void done(VoidCallback f) {
      f();
      Navigator.of(context).pop();
    }

    return SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const _SheetTitle('Stop playing'),
            _tile(
              'At the end of this chapter',
              () => done(player.sleepAtChapterEnd),
            ),
            for (final m in const [10, 15, 30, 45, 60])
              _tile(
                'In $m minutes',
                () => done(() => player.sleepIn(Duration(minutes: m))),
              ),
            if (player.sleep != null)
              _tile('Turn off the timer', () => done(player.cancelSleep)),
            const Divider(height: 17, color: AppColors.track),
            _switch(
              'Fade out before stopping',
              null,
              settings.sleepFade,
              settings.setSleepFade,
            ),
            _switch(
              'Shake for more time',
              'In the last ${PlayerController.sleepWarning} seconds, shake the phone to start the timer again.',
              settings.sleepShake,
              settings.setSleepShake,
            ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }

  Widget _switch(
    String label,
    String? detail,
    bool value,
    void Function(bool) onChanged,
  ) => SwitchListTile(
    contentPadding: const EdgeInsets.symmetric(horizontal: 24),
    title: Text(label),
    subtitle: detail == null
        ? null
        : Text(detail, style: const TextStyle(color: AppColors.muted)),
    value: value,
    onChanged: onChanged,
  );

  Widget _tile(String label, VoidCallback onTap) => ListTile(
    contentPadding: const EdgeInsets.symmetric(horizontal: 24),
    title: Text(label),
    onTap: onTap,
  );
}

class _ChaptersSheet extends StatelessWidget {
  const _ChaptersSheet();

  @override
  Widget build(BuildContext context) {
    final player = context.watch<PlayerController>();
    final chapters = player.book?.chapters ?? const [];
    const height = 56.0;
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * .7,
      child: Column(
        children: [
          const _SheetTitle('Chapters'),
          Expanded(
            child: ListView.builder(
              controller: ScrollController(
                initialScrollOffset: max(0, player.chapterIndex - 2) * height,
              ),
              itemExtent: height,
              itemCount: chapters.length,
              itemBuilder: (context, i) {
                final on = i == player.chapterIndex;
                return ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                  selected: on,
                  selectedColor: AppColors.accent,
                  title: Text(
                    chapters[i].title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontWeight: on ? FontWeight.w700 : null),
                  ),
                  trailing: Text(formatClock(chapters[i].duration)),
                  onTap: () {
                    player.goToChapter(i);
                    Navigator.of(context).pop();
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _BookmarksSheet extends StatelessWidget {
  const _BookmarksSheet();

  @override
  Widget build(BuildContext context) {
    final player = context.watch<PlayerController>();
    final store = context.watch<LibraryStore>();
    final book = player.book;
    if (book == null) return const SizedBox.shrink();
    final marks = store.bookmarksOf(book.id);
    String chapterAt(double t) => book.chapters.isEmpty
        ? book.title
        : book.chapters[book.chapterIndexAt(t)].title;

    Future<void> attempt(Future<void> Function() f, String failed) async {
      final nav = Navigator.of(context);
      final messenger = ScaffoldMessenger.of(context);
      try {
        await f();
      } catch (_) {
        nav.pop();
        messenger.showSnackBar(SnackBar(content: Text(failed)));
      }
    }

    return SizedBox(
      height: MediaQuery.sizeOf(context).height * .6,
      child: Column(
        children: [
          const _SheetTitle('Bookmarks'),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 4, 24, 8),
            child: FilledButton.icon(
              onPressed: () => attempt(
                () => store.addBookmark(
                  book,
                  player.position.value,
                  player.chapter?.title ?? book.title,
                ),
                "Bookmarks are kept on the server, which can't be reached now.",
              ),
              icon: const Icon(Icons.bookmark_add_outlined),
              label: Text('Add at ${formatClock(player.position.value)}'),
            ),
          ),
          Expanded(
            child: marks.isEmpty
                ? const EmptyNote('No bookmarks in this book yet.')
                : ListView(
                    children: [
                      for (final m in marks)
                        ListTile(
                          contentPadding: const EdgeInsets.only(
                            left: 24,
                            right: 12,
                          ),
                          title: Text(
                            m.title,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            [
                              formatClock(m.time),
                              if (chapterAt(m.time) case final c
                                  when c != m.title)
                                c,
                            ].join(', '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          onTap: () {
                            player.seek(m.time);
                            Navigator.of(context).pop();
                          },
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                tooltip: 'Write a note',
                                icon: const Icon(Icons.edit_note_rounded),
                                onPressed: () async {
                                  final chapter = chapterAt(m.time);
                                  final note = await showDialog<String>(
                                    context: context,
                                    builder: (_) => _NoteDialog(
                                      m.title == chapter ? '' : m.title,
                                    ),
                                  );
                                  if (note == null || !context.mounted) return;
                                  await attempt(
                                    () => store.renameBookmark(
                                      m,
                                      note.isEmpty ? chapter : note,
                                    ),
                                    "Notes are kept on the server, which can't be reached now.",
                                  );
                                },
                              ),
                              IconButton(
                                tooltip: 'Delete bookmark',
                                icon: const Icon(Icons.delete_outline_rounded),
                                onPressed: () => attempt(
                                  () => store.removeBookmark(m),
                                  "Couldn't delete the bookmark. Try again.",
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

class _NoteDialog extends StatefulWidget {
  const _NoteDialog(this.note);
  final String note;
  @override
  State<_NoteDialog> createState() => _NoteDialogState();
}

class _NoteDialogState extends State<_NoteDialog> {
  late final _text = TextEditingController(text: widget.note);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Note'),
    content: TextField(
      controller: _text,
      autofocus: true,
      minLines: 2,
      maxLines: 5,
      textCapitalization: TextCapitalization.sentences,
      decoration: const InputDecoration(
        hintText: 'Why you marked this place',
        fillColor: AppColors.raised,
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      TextButton(
        onPressed: () => Navigator.pop(context, _text.text.trim()),
        child: const Text('Save'),
      ),
    ],
  );
}

/// Every place the listener has been in this book. Tapping one goes to where
/// that listening ended.
class _HistorySheet extends StatefulWidget {
  const _HistorySheet();
  @override
  State<_HistorySheet> createState() => _HistorySheetState();
}

class _HistorySheetState extends State<_HistorySheet> {
  List<Stretch> _elsewhere = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final player = context.read<PlayerController>();
    try {
      final list = await player.history.elsewhere(player.book!.id);
      if (mounted) setState(() => _elsewhere = list);
    } catch (_) {
      // Offline: this device's own listening is still there.
    }
  }

  @override
  Widget build(BuildContext context) {
    final player = context.watch<PlayerController>();
    final book = player.book;
    if (book == null) return const SizedBox.shrink();
    final text = Theme.of(context).textTheme;
    final now = DateTime.now();
    final all = [...player.history.here, ..._elsewhere]
      ..sort((a, b) => b.endedAt.compareTo(a.endedAt));
    String clock(DateTime d) => TimeOfDay.fromDateTime(d).format(context);
    final rows = <Widget>[];
    String? day;
    for (final s in all) {
      final d = formatDay(s.endedAt, now);
      if (d != day) {
        day = d;
        rows.add(
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 14, 24, 2),
            child: Text(
              d,
              style: text.titleSmall?.copyWith(color: AppColors.muted),
            ),
          ),
        );
      }
      rows.add(
        ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 24),
          title: Text(
            book.chapters.isEmpty
                ? book.title
                : book.chapters[book.chapterIndexAt(s.to)].title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(
            '${formatClock(s.from)} to ${formatClock(s.to)}'
            '${s.elsewhere ? ', on another device' : ''}',
          ),
          trailing: Text('${clock(s.startedAt)} – ${clock(s.endedAt)}'),
          onTap: () {
            player.seek(s.to, deliberate: true);
            Navigator.of(context).pop();
          },
        ),
      );
    }
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * .7,
      child: Column(
        children: [
          const _SheetTitle('History'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Tap to continue from where that listening ended.',
                style: text.bodyMedium?.copyWith(color: AppColors.muted),
              ),
            ),
          ),
          Expanded(
            child: rows.isEmpty
                ? const EmptyNote('Your listening to this book appears here.')
                : ListView(children: rows),
          ),
        ],
      ),
    );
  }
}
