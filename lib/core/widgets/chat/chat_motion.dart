import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../theme/app_theme.dart';
import '../../theme/motion.dart';
import '../frosted_backdrop.dart';
import '../motion_entrance.dart';
import 'live_motion.dart';

/// Gates the chat effects without rebuilding their host screen. The platform's
/// performance policy includes battery saver as well as low-memory devices.
class ChatMotionGate extends StatefulWidget {
  const ChatMotionGate({super.key, this.reduced = false, required this.builder});

  final bool reduced;
  final Widget Function(BuildContext, bool allowed) builder;

  @override
  State<ChatMotionGate> createState() => _ChatMotionGateState();
}

class _ChatMotionGateState extends State<ChatMotionGate>
    with WidgetsBindingObserver {
  static bool _isForeground(AppLifecycleState? state) =>
      state == null || state == AppLifecycleState.resumed;

  late bool _foreground = _isForeground(WidgetsBinding.instance.lifecycleState);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    FrostedBackdropPolicy.reducedPerformance.addListener(_policyChanged);
  }

  void _policyChanged() => setState(() {});

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final foreground = _isForeground(state);
    if (_foreground != foreground) setState(() => _foreground = foreground);
  }

  @override
  void dispose() {
    FrostedBackdropPolicy.reducedPerformance.removeListener(_policyChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final muted =
        HermesMotion.reduced(context) || !TickerMode.valuesOf(context).enabled;
    return widget.builder(
      context,
      !muted &&
          !widget.reduced &&
          _foreground &&
          !FrostedBackdropPolicy.reducedPerformance.value,
    );
  }
}

/// The transcript hands out an arrival only in its insertion frame, not when
/// a lazy row is rebuilt. Keep an in-progress entrance on a retained row.
class ChatRowEntrance extends StatefulWidget {
  const ChatRowEntrance({
    super.key,
    this.arrival,
    required this.row,
    required this.child,
  });

  final Object? arrival;
  final Object row;
  final Widget child;

  @override
  State<ChatRowEntrance> createState() => _ChatRowEntranceState();
}

class _ChatRowEntranceState extends State<ChatRowEntrance> {
  Object? _arrival;

  @override
  void didUpdateWidget(ChatRowEntrance oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.row != oldWidget.row) _arrival = null;
  }

  @override
  Widget build(BuildContext context) {
    _arrival = widget.arrival ?? _arrival;
    final arrival = _arrival;
    if (arrival == null) return widget.child;
    return ChatMotionGate(
      builder: (context, allowed) => MotionEntrance(
        key: ObjectKey(arrival),
        motionAllowed: allowed,
        child: widget.child,
      ),
    );
  }
}

/// A tint swept over the existing glyphs, not a second copy of the label or
/// Markdown. A paint boundary keeps its frames local to the changing tail.
class ChatShimmer extends StatelessWidget {
  const ChatShimmer({super.key, required this.effectKey, required this.child});

  final Key effectKey;
  final Widget child;

  @override
  Widget build(BuildContext context) => ChatMotionGate(
    builder: (context, allowed) => allowed
        ? _VisibleShimmer(effectKey: effectKey, child: child)
        : child,
  );
}

class _VisibleShimmer extends StatefulWidget {
  const _VisibleShimmer({required this.effectKey, required this.child});

  final Key effectKey;
  final Widget child;

  @override
  State<_VisibleShimmer> createState() => _VisibleShimmerState();
}

class _VisibleShimmerState extends State<_VisibleShimmer>
    with SingleTickerProviderStateMixin {
  late final _sweep = AnimationController(
    vsync: this,
    duration: HermesMotion.chatShimmer,
  );
  ScrollPosition? _position;
  bool _queued = false;
  bool _visible = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    MediaQuery.maybeSizeOf(context);
    final position = Scrollable.maybeOf(context)?.position;
    if (position != _position) {
      _position?.removeListener(_checkAfterLayout);
      _position = position;
      position?.addListener(_checkAfterLayout);
    }
    _checkAfterLayout();
  }

  @override
  void didUpdateWidget(_VisibleShimmer oldWidget) {
    super.didUpdateWidget(oldWidget);
    _checkAfterLayout();
  }

  void _checkAfterLayout() {
    if (_queued) return;
    _queued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _queued = false;
      if (!mounted) return;
      final box = context.findRenderObject();
      if (box is! RenderBox || !box.attached || !box.hasSize) return;
      final viewport = RenderAbstractViewport.maybeOf(box);
      final visible = !box.size.isEmpty &&
          (viewport == null ||
              viewport.paintBounds.overlaps(MatrixUtils.transformRect(
                box.getTransformTo(viewport),
                box.paintBounds,
              )));
      if (visible == _visible) return;
      setState(() => _visible = visible);
      if (visible) {
        _sweep.repeat();
      } else {
        _sweep.stop();
      }
    });
  }

  @override
  void dispose() {
    _position?.removeListener(_checkAfterLayout);
    _sweep.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_visible) return widget.child;
    final tint = Theme.of(context).hermes.accent.withValues(
      alpha: HermesMotion.chatShimmerTint,
    );
    return RepaintBoundary(
      child: LiveSheen.sweep(
        key: widget.effectKey,
        phase: _sweep,
        peak: tint,
        child: RepaintBoundary(child: widget.child),
      ),
    );
  }
}
