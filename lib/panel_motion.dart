import 'package:material_ui/material_ui.dart';

/// Move the existing content, keeping text fields, scroll positions and
/// subscriptions attached to their original elements.
class PanelMotion extends StatefulWidget {
  const PanelMotion({super.key, required this.index, required this.child});
  final int index;
  final Widget child;

  @override
  State<PanelMotion> createState() => _PanelMotionState();
}

class _PanelMotionState extends State<PanelMotion>
    with SingleTickerProviderStateMixin {
  late final _progress = AnimationController(
    vsync: this,
    value: 1,
    duration: const Duration(milliseconds: 205),
  );
  late final _ease = _progress.drive(CurveTween(curve: Curves.easeOutCubic));
  bool _forward = true;
  bool _reduce = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduce = MediaQuery.disableAnimationsOf(context);
    if (_reduce && _progress.isAnimating) _progress.value = 1;
  }

  @override
  void didUpdateWidget(PanelMotion oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.index == oldWidget.index || _reduce) return;
    _forward = widget.index > oldWidget.index;
    _progress.forward(from: 0);
  }

  @override
  void dispose() {
    _progress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ClipRect(
    child: FadeTransition(
      opacity: _ease.drive(Tween<double>(begin: .35, end: 1)),
      child: SlideTransition(
        textDirection: Directionality.of(context),
        position: _ease.drive(
          Tween<Offset>(
            begin: Offset(_forward ? .045 : -.045, 0),
            end: Offset.zero,
          ),
        ),
        child: widget.child,
      ),
    ),
  );
}
