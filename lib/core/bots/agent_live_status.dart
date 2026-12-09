import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

enum AgentLiveStatus { idle, working, waiting, failed }

AgentLiveStatus agentLiveStatus({required bool running, required bool waiting, required bool failed}) =>
    waiting ? AgentLiveStatus.waiting : running ? AgentLiveStatus.working : failed ? AgentLiveStatus.failed : AgentLiveStatus.idle;

class AgentLiveHalo extends StatefulWidget {
  const AgentLiveHalo({super.key, required this.status, required this.child});
  final AgentLiveStatus status;
  final Widget child;

  @override
  State<AgentLiveHalo> createState() => _AgentLiveHaloState();
}

class _AgentLiveHaloState extends State<AgentLiveHalo> with SingleTickerProviderStateMixin {
  late final AnimationController _clock = AnimationController(vsync: this, duration: const Duration(milliseconds: 2400));

  void _sync() {
    if (widget.status != AgentLiveStatus.idle && !(MediaQuery.maybeDisableAnimationsOf(context) ?? false) && TickerMode.valuesOf(context).enabled) {
      if (!_clock.isAnimating) _clock.repeat(reverse: true);
    } else {
      _clock.stop();
    }
  }

  @override
  void didChangeDependencies() { super.didChangeDependencies(); _sync(); }
  @override
  void didUpdateWidget(covariant AgentLiveHalo oldWidget) { super.didUpdateWidget(oldWidget); _sync(); }
  @override
  void dispose() { _clock.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    if (widget.status == AgentLiveStatus.idle) return widget.child;
    final colors = Theme.of(context).hermes;
    final color = switch (widget.status) {
      AgentLiveStatus.working => Colors.green,
      AgentLiveStatus.waiting => colors.warning,
      AgentLiveStatus.failed => Colors.red,
      AgentLiveStatus.idle => Colors.transparent,
    };
    return AnimatedBuilder(animation: _clock, child: widget.child, builder: (context, child) => DecoratedBox(
      key: ValueKey('agent-live-${widget.status.name}'),
      decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: color, width: 2), boxShadow: [BoxShadow(color: color.withValues(alpha: .25 + .15 * _clock.value), blurRadius: 5 + 3 * _clock.value)]),
      child: widget.status == AgentLiveStatus.working &&
              !(MediaQuery.maybeDisableAnimationsOf(context) ?? false)
          ? Transform.translate(offset: Offset(0, -1.5 * _clock.value), child: child)
          : child,
    ));
  }
}
