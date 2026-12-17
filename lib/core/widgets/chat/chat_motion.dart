import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../theme/app_theme.dart';
import '../../theme/motion.dart';
import 'live_motion.dart';

class ChatMotionGate extends StatefulWidget {
  const ChatMotionGate({super.key, this.reduced = false, required this.builder});

  final bool reduced;
  final Widget Function(BuildContext, bool allowed) builder;

  @override
  State<ChatMotionGate> createState() => _ChatMotionGateState();
}

class _ChatMotionGateState extends State<ChatMotionGate> {
  late final ChatMotionPolicy _motion;

  @override
  void initState() {
    super.initState();
    _motion = ChatMotionPolicy(() => setState(() {}));
  }

  @override
  void dispose() {
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      widget.builder(context, _motion.allows(context) && !widget.reduced);
}

/// Sweeps a tint over already-painted ink. Visibility and motion policy
/// change only the paint layer, never the child's element or layout.
class ChatShimmer extends StatefulWidget {
  const ChatShimmer({super.key, required this.effectKey, required this.child});

  final Key effectKey;
  final Widget child;

  @override
  State<ChatShimmer> createState() => _ChatShimmerState();
}

class _ChatShimmerState extends State<ChatShimmer>
    with SingleTickerProviderStateMixin {
  late final _sweep = AnimationController(
    vsync: this,
    duration: HermesMotion.chatShimmer,
  );
  late final ChatMotionPolicy _motion;
  ScrollPosition? _position;
  bool _queued = false;
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    _motion = ChatMotionPolicy(() => setState(() {}));
  }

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
  void didUpdateWidget(ChatShimmer oldWidget) {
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
      if (visible != _visible) setState(() => _visible = visible);
    });
  }

  @override
  void dispose() {
    _position?.removeListener(_checkAfterLayout);
    _motion.dispose();
    _sweep.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final active = _motion.allows(context) && _visible;
    if (active && !_sweep.isAnimating) {
      _sweep.repeat();
    } else if (!active && _sweep.isAnimating) {
      _sweep.stop();
    }
    final tint = Theme.of(context).hermes.accent.withValues(
      alpha: HermesMotion.chatShimmerTint,
    );
    return AnimatedBuilder(
      animation: _sweep,
      child: widget.child,
      builder: (context, child) => _ShimmerMask(
        key: widget.effectKey,
        onSizeChanged: _checkAfterLayout,
        shaderCallback: active ? (bounds) {
          final shift = bounds.width * (2 * _sweep.value - 1);
          return LinearGradient(
            colors: [Colors.transparent, tint, Colors.transparent],
            stops: const [0.35, 0.5, 0.65],
          ).createShader(bounds.shift(Offset(shift, 0)));
        } : null,
        child: child,
      ),
    );
  }
}

class _ShimmerMask extends SingleChildRenderObjectWidget {
  const _ShimmerMask({
    required this.shaderCallback,
    required this.onSizeChanged,
    super.child,
    super.key,
  });

  final ShaderCallback? shaderCallback;
  final VoidCallback onSizeChanged;

  @override
  _RenderShimmerMask createRenderObject(BuildContext context) =>
      _RenderShimmerMask(shaderCallback, onSizeChanged);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderShimmerMask renderObject,
  ) {
    renderObject
      ..effect = shaderCallback
      ..onSizeChanged = onSizeChanged;
  }
}

class _RenderShimmerMask extends RenderShaderMask {
  _RenderShimmerMask(ShaderCallback? effect, this.onSizeChanged)
    : _active = effect != null,
      super(shaderCallback: effect ?? _unusedShader, blendMode: BlendMode.srcATop);

  bool _active;
  VoidCallback onSizeChanged;
  Size? _lastSize;

  @override
  void performLayout() {
    super.performLayout();
    if (_lastSize != size) {
      _lastSize = size;
      onSizeChanged();
    }
  }

  static Shader _unusedShader(Rect bounds) =>
      throw StateError('An idle shimmer does not paint a shader.');

  set effect(ShaderCallback? callback) {
    final active = callback != null;
    if (active != _active) {
      _active = active;
      markNeedsCompositingBitsUpdate();
      markNeedsPaint();
    }
    shaderCallback = callback ?? _unusedShader;
  }

  @override
  bool get alwaysNeedsCompositing => _active && super.alwaysNeedsCompositing;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_active) {
      super.paint(context, offset);
    } else {
      layer = null;
      final content = child;
      if (content != null) context.paintChild(content, offset);
    }
  }
}
