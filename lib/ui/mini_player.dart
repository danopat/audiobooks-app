import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../player/player_controller.dart';
import 'format.dart';
import 'player_page.dart';
import 'theme.dart';
import 'widgets.dart';

/// What is playing, on every screen. Tap or swipe up for the player.
class MiniPlayer extends StatelessWidget {
  const MiniPlayer({super.key});

  @override
  Widget build(BuildContext context) {
    final player = context.watch<PlayerController>();
    final book = player.book;
    if (book == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (player.returnTo != null)
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: ReturnButton(),
            ),
          Material(
            color: AppColors.raised,
            borderRadius: BorderRadius.circular(16),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => showPlayer(context),
              child: GestureDetector(
                onVerticalDragEnd: (d) {
                  if ((d.primaryVelocity ?? 0) < -200) showPlayer(context);
                },
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(8, 8, 10, 8),
                  child: Row(
                    children: [
                      Cover(book, size: 48),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              book.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            ValueListenableBuilder(
                              valueListenable: player.position,
                              builder: (_, position, _) => Text(
                                _status(player, position),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 13,
                                  color: Color(0xFFBFC2CB),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      PlayBookButton(book, accent: true),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _status(PlayerController player, double position) {
    if (player.error != null) return player.error!;
    final c = player.chapter;
    if (player.loading || c == null) return 'Opening';
    return '${formatLength((c.end - position) / player.speed)} left in chapter';
  }
}
