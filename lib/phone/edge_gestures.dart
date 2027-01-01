import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Keeps Android from taking a drag that starts on [child] near the edge of
/// the screen as its Back gesture.
class KeepFromBack extends StatefulWidget {
  const KeepFromBack({super.key, required this.child});
  final Widget child;
  @override
  State<KeepFromBack> createState() => _KeepFromBackState();
}

class _KeepFromBackState extends State<KeepFromBack> {
  static const _channel = MethodChannel('com.danopat.audiobooks_app/gestures');
  Rect? _sent;

  Future<void> _send(Rect? r) async {
    if (!Platform.isAndroid || r == _sent) return;
    _sent = r;
    try {
      await _channel.invokeMethod<void>(
        'keepFromBack',
        r == null
            ? null
            : [r.left.floor(), r.top.floor(), r.right.ceil(), r.bottom.ceil()],
      );
    } on PlatformException {
      // Only a convenience.
    } on MissingPluginException {
      // No window, as in tests.
    }
  }

  void _measure() {
    final box = mounted ? context.findRenderObject() as RenderBox? : null;
    if (box == null || !box.hasSize) return;
    final scale = MediaQuery.devicePixelRatioOf(context);
    final r = box.localToGlobal(Offset.zero) & box.size;
    // Up to the edges, where the gesture starts.
    unawaited(
      _send(
        Rect.fromLTRB(
          0,
          r.top * scale,
          MediaQuery.sizeOf(context).width * scale,
          r.bottom * scale,
        ),
      ),
    );
  }

  @override
  void dispose() {
    unawaited(_send(null));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Built again each second while playing, so it also follows the slide-in
    // of the page and a screen that turns.
    WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
    return widget.child;
  }
}
