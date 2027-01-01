import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../data/library_store.dart';
import '../data/stats.dart';
import 'format.dart';
import 'theme.dart';
import 'widgets.dart';

const _weekdays = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];

class StatsPage extends StatefulWidget {
  const StatsPage({super.key});
  @override
  State<StatsPage> createState() => _StatsPageState();
}

class _StatsPageState extends State<StatsPage> {
  late final Future<ListeningStats> _stats = context
      .read<LibraryStore>()
      .stats();
  bool _year = false;

  @override
  Widget build(BuildContext context) {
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
              child: Semantics(
                header: true,
                child: Text('Your listening', style: text.headlineLarge),
              ),
            ),
            FutureBuilder(
              future: _stats,
              builder: (context, snap) {
                if (snap.hasError) return EmptyNote(messageOf(snap.error!));
                final s = snap.data;
                return s == null
                    ? const Padding(
                        padding: EdgeInsets.all(60),
                        child: Center(child: CircularProgressIndicator()),
                      )
                    : _body(context, s);
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _body(BuildContext context, ListeningStats s) {
    final store = context.watch<LibraryStore>();
    final text = Theme.of(context).textTheme;
    final now = DateTime.now();
    final bars = _year ? s.year(now) : s.week(now);
    final streak = s.streak(now);
    final finished = store.books.where((b) {
      final p = store.progressOf(b.id);
      if (p == null || !p.isFinished) return false;
      final at = DateTime.fromMillisecondsSinceEpoch(
        p.finishedAt ?? p.lastUpdate,
      );
      return at.isAfter(DateTime(now.year - 1, now.month, now.day));
    }).length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(gutter, 16, gutter, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SegmentedButton(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: false, label: Text('7 days')),
              ButtonSegment(value: true, label: Text('12 months')),
            ],
            selected: {_year},
            onSelectionChanged: (v) => setState(() => _year = v.single),
          ),
          const SizedBox(height: 20),
          // A new key for each kind, so that the latest bar is picked again.
          TimeBars(
            bars,
            key: ValueKey(_year),
            short: _year
                ? (d) => monthNames[d.month - 1][0]
                : (d) => _weekdays[d.weekday - 1].substring(0, 3),
            long: _year
                ? (d) => '${monthNames[d.month - 1]} ${d.year}'
                : (d) => d.day == now.day ? 'Today' : _weekdays[d.weekday - 1],
            period: _year ? 'the last 12 months' : 'the last 7 days',
          ),
          const SizedBox(height: 20),
          StatRow('All time', _length(s.total)),
          StatRow('Days in a row', '$streak'),
          StatRow('Books finished in the last year', '$finished'),
          if (s.books.isNotEmpty) ...[
            const SizedBox(height: 24),
            Text('Most listened to', style: text.titleMedium),
            const SizedBox(height: 4),
            for (final (_, title, seconds) in s.books.take(5))
              StatRow(title, formatLength(seconds)),
          ],
        ],
      ),
    );
  }
}

String _length(double s) => s < 60 ? 'None' : formatLength(s);

/// Listening time as bars. Tapping one shows its time above the chart.
class TimeBars extends StatefulWidget {
  const TimeBars(
    this.bars, {
    super.key,
    required this.short,
    required this.long,
    required this.period,
  });
  final List<(DateTime, double)> bars;
  final String Function(DateTime) short;
  final String Function(DateTime) long;
  final String period;
  @override
  State<TimeBars> createState() => _TimeBarsState();
}

class _TimeBarsState extends State<TimeBars> {
  late int _picked = widget.bars.length - 1;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final bars = widget.bars;
    final most = bars.fold(0.0, (m, b) => max(m, b.$2));
    final sum = bars.fold(0.0, (m, b) => m + b.$2);
    final (day, time) = bars[_picked];
    const height = 140.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(_length(sum), style: text.headlineLarge),
        Text(
          'in ${widget.period}',
          style: text.bodyLarge?.copyWith(color: AppColors.muted),
        ),
        const SizedBox(height: 16),
        Text('${widget.long(day)}: ${_length(time)}', style: text.titleSmall),
        const SizedBox(height: 8),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            for (final (i, (d, v)) in bars.indexed)
              Expanded(
                child: Semantics(
                  button: true,
                  selected: i == _picked,
                  label: '${widget.long(d)}, ${_length(v)}',
                  excludeSemantics: true,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => setState(() => _picked = i),
                    child: Column(
                      children: [
                        Container(
                          height: height,
                          alignment: Alignment.bottomCenter,
                          decoration: const BoxDecoration(
                            border: Border(
                              bottom: BorderSide(color: AppColors.track),
                            ),
                          ),
                          child: Container(
                            width: 18,
                            height: v < 60
                                ? 0
                                : max(4, v / most * (height - 1)),
                            decoration: BoxDecoration(
                              color: i == _picked
                                  ? AppColors.accent
                                  : const Color(0xFF9A7145),
                              borderRadius: const BorderRadius.vertical(
                                top: Radius.circular(4),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 6),
                        FittedBox(
                          child: Text(
                            widget.short(d),
                            style: text.labelMedium?.copyWith(
                              color: i == _picked
                                  ? AppColors.text
                                  : AppColors.muted,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}
