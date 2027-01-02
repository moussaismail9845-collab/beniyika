import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' as widgets show TextFieldTapRegion, WidgetsBindingObserver, WidgetsBinding, Scrollable;
import 'package:material_ui/material_ui.dart';

import 'app_localizations.dart';
import 'dashboard_common.dart';

/// Separate make and model inputs, shared by walk-ins and appointments.
/// The catalog is offline; arbitrary vehicle names are accepted.
class VehicleIdentityField extends StatefulWidget {
  const VehicleIdentityField({
    super.key,
    required this.controller,
    required this.onSelected,
  });

  final TextEditingController controller;
  final ValueChanged<String> onSelected;

  @override
  State<VehicleIdentityField> createState() => _VehicleIdentityFieldState();
}

class _VehicleIdentityFieldState extends State<VehicleIdentityField> with widgets.WidgetsBindingObserver {
  final _make = TextEditingController();
  final _model = TextEditingController();
  final _makeFocus = FocusNode();
  final _modelFocus = FocusNode();
  bool _showMake = false, _showModel = false, _writing = false;
  String _makeKey = '', _lastCombined = '';

  final _sectionKey = GlobalKey();
  final _fieldsKey = GlobalKey();
  final _optionsKey = GlobalKey();
  double _optionsHeight = 200;
  bool _revealScheduled = false;

  void _scheduleReveal() {
    if (_revealScheduled || !mounted ||
        !(_showMake && _makeFocus.hasFocus || _showModel && _modelFocus.hasFocus)) {
      return;
    }
    _revealScheduled = true;
    widgets.WidgetsBinding.instance.addPostFrameCallback((_) {
      _revealScheduled = false;
      if (!mounted || !(_showMake && _makeFocus.hasFocus || _showModel && _modelFocus.hasFocus)) {
        return;
      }
      if (_optionsKey.currentContext == null) return;
      final outer = widgets.Scrollable.maybeOf(context);
      if (outer == null || !outer.position.hasViewportDimension || !outer.position.hasPixels) {
        return;
      }
      final viewportHeight = outer.position.viewportDimension;
      final fieldsBox = _fieldsKey.currentContext?.findRenderObject();
      final fieldsHeight = fieldsBox is RenderBox && fieldsBox.hasSize ? fieldsBox.size.height : 64.0;
      final cap = (viewportHeight - fieldsHeight - 12).clamp(48.0, 200.0).toDouble();
      if ((_optionsHeight - cap).abs() > .5) {
        setState(() => _optionsHeight = cap);
        _scheduleReveal();
        return;
      }
      final section = _sectionKey.currentContext;
      final sectionBox = section?.findRenderObject();
      if (section == null || sectionBox is! RenderBox || !sectionBox.hasSize) {
        return;
      }
      final oversized = sectionBox.size.height > viewportHeight;
      final target = oversized ? (_optionsKey.currentContext ?? section) : section;
      final targetBox = target.findRenderObject();
      final viewportBox = outer.context.findRenderObject();
      if (targetBox is RenderBox && targetBox.hasSize && viewportBox is RenderBox && viewportBox.hasSize) {
        final top = targetBox.localToGlobal(Offset.zero).dy;
        final visibleTop = viewportBox.localToGlobal(Offset.zero).dy;
        if (top >= visibleTop - 1 && top + targetBox.size.height <= visibleTop + viewportHeight + 1) {
          return;
        }
      }
      unawaited(widgets.Scrollable.ensureVisible(target, alignment: oversized ? 1 : 0, duration: Duration.zero));
    });
  }

  @override
  void didChangeMetrics() => _scheduleReveal();


  Iterable<String> get _brands => {...carBrandSuggestions, ...carModelsByBrand.keys};

  String? _canonicalBrand(String text) {
    final key = vehicleSearchKey(text);
    if (key.isEmpty) return null;
    for (final brand in _brands) {
      if (vehicleSearchKey(brand) == key) return brand;
    }
    return null;
  }

  void _setText(TextEditingController controller, String text) {
    if (controller.text == text) return;
    controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
  }

  void _readCombined(String raw) {
    _lastCombined = raw;
    final value = raw.trim();
    final words = value.isEmpty ? <String>[] : value.split(RegExp(r'\s+'));
    var make = value;
    var model = '';
    // Preserve multi-word known makes and don't guess the split of uncommon
    // historical vehicle names.
    for (var count = words.length; count > 0; count--) {
      final prefix = words.take(count).join(' ');
      if (_canonicalBrand(prefix) != null) {
        make = prefix;
        model = words.skip(count).join(' ');
        break;
      }
    }
    _setText(_make, make);
    _setText(_model, model);
    _makeKey = vehicleSearchKey(make);
  }

  @override
  void initState() {
    super.initState();
    widgets.WidgetsBinding.instance.addObserver(this);
    _readCombined(widget.controller.text);
    widget.controller.addListener(_externalChanged);
    _makeFocus.addListener(_focusChanged);
    _modelFocus.addListener(_focusChanged);
  }

  @override
  void didUpdateWidget(covariant VehicleIdentityField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_externalChanged);
      _readCombined(widget.controller.text);
      widget.controller.addListener(_externalChanged);
      _showMake = false;
      _showModel = false;
    }
  }

  void _externalChanged() {
    if (!mounted || _writing || widget.controller.text == _lastCombined) return;
    setState(() {
      _readCombined(widget.controller.text);
      _showMake = false;
      _showModel = false;
    });
  }

  void _focusChanged() {
    if (!mounted) return;
    setState(() {
      _showMake = _makeFocus.hasFocus;
      _showModel = _modelFocus.hasFocus;
    });
    _scheduleReveal();
  }

  void _publish() {
    final value = [_make.text.trim(), _model.text.trim()]
        .where((part) => part.isNotEmpty).join(' ');
    _lastCombined = value;
    _writing = true;
    try {
      _setText(widget.controller, value);
    } finally {
      _writing = false;
    }
    // Never infer size from just a make or an empty model.
    widget.onSelected(_model.text.trim().isEmpty ? '' : value);
  }

  void _makeChanged(String text) {
    final key = vehicleSearchKey(text);
    if (key != _makeKey) _model.clear();
    _makeKey = key;
    setState(() { _showMake = true; _showModel = false; });
    _publish();
    _scheduleReveal();
  }

  void _chooseMake(String value) {
    final key = vehicleSearchKey(value);
    if (key != _makeKey) _model.clear();
    _makeKey = key;
    _setText(_make, value);
    setState(() { _showMake = false; _showModel = true; });
    _publish();
    _modelFocus.requestFocus();
    _scheduleReveal();
  }

  void _chooseModel(String value) {
    _setText(_model, value);
    setState(() => _showModel = false);
    _publish();
  }

  @override
  void dispose() {
    widgets.WidgetsBinding.instance.removeObserver(this);
    widget.controller.removeListener(_externalChanged);
    _makeFocus.removeListener(_focusChanged);
    _modelFocus.removeListener(_focusChanged);
    _makeFocus.dispose();
    _modelFocus.dispose();
    _make.dispose();
    _model.dispose();
    super.dispose();
  }

  Widget _options(List<String> choices, ValueChanged<String> onSelected, String scope) =>
      Container(
        key: _optionsKey,
        margin: const EdgeInsets.only(top: 4),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surface,
          border: Border.all(color: dashboardOutline),
          borderRadius: BorderRadius.circular(12),
        ),
        constraints: BoxConstraints(maxHeight: _optionsHeight),
        child: Material(
          type: MaterialType.transparency,
          borderRadius: BorderRadius.circular(12),
          clipBehavior: Clip.antiAlias,
          child: ListView.builder(
            key: ValueKey(scope),
            primary: false,
            padding: EdgeInsets.zero,
            shrinkWrap: true,
            itemCount: choices.length,
            itemBuilder: (context, i) => ListTile(
              dense: true,
              title: Text(choices[i]),
              onTap: () => onSelected(choices[i]),
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final makeQuery = vehicleSearchKey(_make.text);
    final modelQuery = vehicleSearchKey(_model.text);
    final brand = _canonicalBrand(_make.text);
    final makes = _showMake && _makeFocus.hasFocus && makeQuery.isNotEmpty
        ? _brands.where((b) => vehicleSearchKey(b).startsWith(makeQuery)).take(24).toList()
        : const <String>[];
    final models = _showModel && _modelFocus.hasFocus && brand != null
        ? (carModelsByBrand[brand] ?? const <String>[])
            .where((m) => vehicleSearchKey(m).startsWith(modelQuery)).toList()
        : const <String>[];
    final makeField = TextField(
      key: const ValueKey('vehicle_identity_input'),
      controller: _make, focusNode: _makeFocus,
      textCapitalization: TextCapitalization.words, textInputAction: TextInputAction.next,
      onTap: () { setState(() => _showMake = true); _scheduleReveal(); },
      onChanged: _makeChanged, onSubmitted: (_) { _publish(); _modelFocus.requestFocus(); },
      decoration: InputDecoration(labelText: context.l10n.text('vehicle_make_label')),
    );
    final modelField = TextField(
      key: const ValueKey('vehicle_model_input'),
      controller: _model, focusNode: _modelFocus, enabled: _make.text.trim().isNotEmpty,
      textCapitalization: TextCapitalization.words, textInputAction: TextInputAction.done,
      onTap: () { setState(() => _showModel = true); _scheduleReveal(); },
      onChanged: (_) { setState(() => _showModel = true); _publish(); _scheduleReveal(); },
      onSubmitted: (_) { _publish(); _modelFocus.unfocus(); },
      decoration: InputDecoration(labelText: context.l10n.text('vehicle_model_label')),
    );
    return widgets.TextFieldTapRegion(
      child: Column(key: _sectionKey, mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          LayoutBuilder(key: _fieldsKey, builder: (context, constraints) {
            final narrow = !constraints.maxWidth.isFinite || constraints.maxWidth < 260 || MediaQuery.textScalerOf(context).scale(14) > 21;
            return narrow
                ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [makeField, const SizedBox(height: 8), modelField])
                : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: makeField), const SizedBox(width: 8), Expanded(child: modelField)]);
          }),
          if (makes.isNotEmpty) _options(makes, _chooseMake, 'make:$makeQuery')
          else if (models.isNotEmpty) _options(models, _chooseModel, 'model:$brand:$modelQuery'),
        ]),
    );
  }
}

/// Durations are based on actual recorded events, not the appointment date.
/// Old records that do not contain a timestamp display an unknown duration.
Map<String, Duration?> ticketStageDurations(
  Map<String, dynamic> ticket, {
  required DateTime now,
}) {
  final status = ticket['status']?.toString();
  final arrival = dateTime(ticket['created_at']);
  final started = dateTime(ticket['started_at']);
  final ready = dateTime(ticket['ready_at']);
  final completed = dateTime(ticket['completed_at']);
  Duration? between(DateTime? from, DateTime? until) {
    if (from == null || until == null || until.isBefore(from)) return null;
    return until.difference(from);
  }

  if (!const ['waiting', 'washing', 'ready', 'returning', 'delivered'].contains(status)) {
    return const {};
  }
  return {
    'waiting': between(arrival, started ?? (status == 'waiting' ? now : null)),
    'washing': between(started, ready ?? (status == 'washing' ? now : null)),
    'ready': between(ready, completed ?? (status == 'ready' || status == 'returning' ? now : null)),
    'total_duration': (status == 'delivered' || status == 'returning') && started == null && ready == null
        ? null : between(arrival, status == 'delivered' ? completed : now),
  };
}

String stageDurationText(Duration? duration, String minuteUnit) =>
    duration == null ? '—' : '${duration.inMinutes} $minuteUnit';

/// Updates independently so opening a detail panel never freezes its timer.
class TicketStageTimeline extends StatefulWidget {
  const TicketStageTimeline({
    super.key,
    required this.ticket,
    this.foreground = dashboardText,
  });

  final Map<String, dynamic> ticket;
  final Color foreground;

  @override
  State<TicketStageTimeline> createState() => _TicketStageTimelineState();
}

class _TicketStageTimelineState extends State<TicketStageTimeline> {
  Timer? _clock;

  @override
  void initState() {
    super.initState();
    if (widget.ticket['status'] == 'delivered') return;
    _clock = Timer.periodic(const Duration(seconds: 15), (_) {
      if (mounted && widget.ticket['status'] != 'delivered') setState(() {});
    });
  }

  @override
  void dispose() {
    _clock?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final durations = ticketStageDurations(widget.ticket, now: DateTime.now());
    if (durations.isEmpty) return const SizedBox.shrink();
    final unit = context.l10n.text('minutes_short');
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        color: (widget.foreground==dashboardText?Theme.of(context).colorScheme.onSurface:widget.foreground).withValues(alpha: 0.08),
      ),
      padding: const EdgeInsets.all(10),
      child: Column(
        children: [
          for (final entry in durations.entries)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      context.l10n.text(entry.key == 'ready'
                          ? 'awaiting_delivery'
                          : entry.key),
                      style: TextStyle(color: (widget.foreground==dashboardText?Theme.of(context).colorScheme.onSurface:widget.foreground), fontSize: 13),
                    ),
                  ),
                  Text(
                    stageDurationText(entry.value, unit),
                    style: TextStyle(
                      color: (widget.foreground==dashboardText?Theme.of(context).colorScheme.onSurface:widget.foreground),
                      fontWeight: FontWeight.w700,
                      fontSize: 13,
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

/// The local guard is set synchronously, before the first await. The server
/// still enforces its own unique request key and payment/status constraints.
class WorkflowActionButton extends StatefulWidget {
  const WorkflowActionButton({
    super.key,
    required this.label,
    required this.icon,
    required this.action,
    this.outlined = false,
    this.compact = false,
    this.backgroundColor,
    this.foregroundColor,
  });

  final String label;
  final IconData icon;
  final Future<void> Function()? action;
  final bool outlined;
  final bool compact;
  final Color? backgroundColor;
  final Color? foregroundColor;

  @override
  State<WorkflowActionButton> createState() => _WorkflowActionButtonState();
}

class _WorkflowActionButtonState extends State<WorkflowActionButton> {
  bool _busy = false;

  Future<void> _run() async {
    if (_busy || widget.action == null) return;
    setState(() => _busy = true);
    unawaited(HapticFeedback.selectionClick());
    try {
      await widget.action!();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final icon = _busy
        ? const SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : Icon(widget.icon);
    final action = _busy || widget.action == null ? null : _run;
    if (widget.compact) {
      return Tooltip(
        message: widget.label,
        child: SizedBox(
          width: 88,
          height: 48,
          child: FilledButton(
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              minimumSize: const Size(48, 48),
              backgroundColor: widget.backgroundColor,
              foregroundColor: widget.foregroundColor,
              disabledBackgroundColor: widget.backgroundColor?.withValues(alpha: .60),
              disabledForegroundColor: widget.foregroundColor,
            ),
            onPressed: action,
            child: _busy ? icon : FittedBox(fit: BoxFit.scaleDown,
              child: Text(widget.label, maxLines: 1, softWrap: false)),
          ),
        ),
      );
    }
    final label = Text(widget.label);
    return widget.outlined
        ? OutlinedButton.icon(
            style: OutlinedButton.styleFrom(backgroundColor: dashboardPanelRaised, foregroundColor: dashboardText),
            onPressed: action, icon: icon, label: label)
        : FilledButton.icon(onPressed: action, icon: icon, label: label);
  }
}


// Statistics use only completed, chronologically valid stage measurements.
// Missing legacy timestamps do not count as zero-minute washes.
Map<String, Duration?> averageStageDurations(List<Map<String, dynamic>> tickets) {
  final samples = <String, List<int>>{
    'waiting': [], 'washing': [], 'ready': [], 'total_duration': [],
  };
  for (final ticket in tickets) {
    if (ticket['status'] != 'delivered') continue;
    final completed = dateTime(ticket['completed_at']);
    if (completed == null) continue;
    final durations = ticketStageDurations(ticket, now: completed);
    for (final entry in samples.entries) {
      final duration = durations[entry.key];
      if (duration != null) entry.value.add(duration.inSeconds);
    }
  }
  return {
    for (final entry in samples.entries)
      entry.key: entry.value.isEmpty ? null : Duration(seconds:
          (entry.value.reduce((a,b) => a+b) / entry.value.length).round()),
  };
}

class StagePerformanceCard extends StatelessWidget {
  const StagePerformanceCard({super.key, required this.tickets});
  final List<Map<String, dynamic>> tickets;

  @override
  Widget build(BuildContext context) {
    final averages = averageStageDurations(tickets);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(context.l10n.text('today_avg_stage_time'),
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 6),
            for (final entry in averages.entries)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(children: [
                  Expanded(child: Text(context.l10n.text(entry.key == 'ready' ? 'awaiting_delivery' : entry.key))),
                  Text(stageDurationText(entry.value, context.l10n.text('minutes_short')),
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                ]),
              ),
          ],
        ),
      ),
    );
  }
}
