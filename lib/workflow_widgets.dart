import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'app_localizations.dart';
import 'dashboard_common.dart';

/// One controlled input, shared by walk-in registration and appointments.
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

class _VehicleIdentityFieldState extends State<VehicleIdentityField> {
  final _focus = FocusNode();
  bool _showChoices = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(_focusChanged);
  }

  void _focusChanged() {
    if (mounted) {
      setState(() {
        _showChoices = _focus.hasFocus && widget.controller.text.trim().isNotEmpty;
      });
    }
  }

  void _select(String value) {
    widget.controller.value = TextEditingValue(
      text: value,
      selection: TextSelection.collapsed(offset: value.length),
    );
    widget.onSelected(value);
    setState(() => _showChoices = carModelsByBrand.containsKey(value));
  }

  @override
  void dispose() {
    _focus.removeListener(_focusChanged);
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final choices = _showChoices && _focus.hasFocus
        ? carBrandModelOptions(widget.controller.text).toList()
        : const <String>[];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          key: const ValueKey('vehicle_identity_input'),
          controller: widget.controller,
          focusNode: _focus,
          textCapitalization: TextCapitalization.words,
          textInputAction: TextInputAction.next,
          onChanged: (_) => setState(() => _showChoices = true),
          onSubmitted: (value) {
            widget.onSelected(value);
            setState(() => _showChoices = false);
            FocusScope.of(context).nextFocus();
          },
          decoration: InputDecoration(
            labelText: context.l10n.text('car_brand_model'),
            prefixIcon: const Icon(Icons.directions_car_outlined),
          ),
        ),
        if (choices.isNotEmpty)
          Container(
            margin: const EdgeInsets.only(top: 4),
            decoration: BoxDecoration(
              color: Colors.white,
              border: Border.all(color: dashboardMuted.withValues(alpha: 0.25)),
              borderRadius: BorderRadius.circular(12),
            ),
            constraints: const BoxConstraints(maxHeight: 200),
            child: Material(
              type: MaterialType.transparency,
              borderRadius: BorderRadius.circular(12),
              clipBehavior: Clip.antiAlias,
              child: ListView.builder(
                primary: false,
                padding: EdgeInsets.zero,
                shrinkWrap: true,
                itemCount: choices.length,
                itemBuilder: (context, index) => ListTile(
                  dense: true,
                  title: Text(choices[index]),
                  onTap: () => _select(choices[index]),
                ),
              ),
            ),
          ),
      ],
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
    this.foreground = dashboardNavy,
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
        color: widget.foreground.withValues(alpha: 0.08),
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
                      style: TextStyle(color: widget.foreground, fontSize: 13),
                    ),
                  ),
                  Text(
                    stageDurationText(entry.value, unit),
                    style: TextStyle(
                      color: widget.foreground,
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
  });

  final String label;
  final IconData icon;
  final Future<void> Function()? action;
  final bool outlined;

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
    final label = Text(widget.label);
    return widget.outlined
        ? OutlinedButton.icon(
            style: OutlinedButton.styleFrom(backgroundColor: Colors.white, foregroundColor: dashboardNavy),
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
