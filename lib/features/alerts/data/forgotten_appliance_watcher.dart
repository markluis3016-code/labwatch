import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../shared/models/lab.dart';
import '../../../shared/models/lab_alert.dart';
import '../../../shared/models/reservation.dart';
import '../../authentication/data/auth_repository.dart';
import '../../control/data/device_simulation_repository.dart';
import '../../labs/data/lab_repository.dart';
import '../../scheduling/data/reservation_repository.dart';
import 'alert_repository.dart';

/// Detects simulated laboratory appliances left ON after a scheduled session
/// ends and raises/resolves warnings through the existing alerts/notifications
/// system.
///
/// Simulation-only: reads local simulated appliance states (no physical IoT).
/// Runs while an administrator or staff member has LabWatch open.
class ForgottenApplianceWatcher {
  ForgottenApplianceWatcher(this._alerts);

  final AlertRepository _alerts;

  static const _sourcePrefix = 'sim_forgotten';
  static const _category = AlertCategory.energy;
  static const _severity = AlertSeverity.warning;

  static String sourceKey({
    required String labId,
    required SimDeviceKind appliance,
    required DateTime turnedOnAt,
  }) =>
      '$_sourcePrefix:$labId:${appliance.storageKey}:${turnedOnAt.millisecondsSinceEpoch}';

  static String alertId({
    required String labId,
    required SimDeviceKind appliance,
    required DateTime turnedOnAt,
  }) =>
      AlertRepository.deterministicId(
        category: _category,
        labId: labId,
        sourceKey: sourceKey(
          labId: labId,
          appliance: appliance,
          turnedOnAt: turnedOnAt,
        ),
      );

  Future<void> evaluate({
    required List<Lab> labs,
    required List<Reservation> reservations,
    required SimulationControlState simulation,
    required String actorId,
    required DateTime now,
    List<LabAlert> openAlerts = const <LabAlert>[],
  }) async {
    if (!simulation.loaded) return;

    final reservationsByLab = <String, List<Reservation>>{};
    for (final reservation in reservations) {
      if (reservation.status != ReservationStatus.approved) continue;
      reservationsByLab
          .putIfAbsent(reservation.labId, () => <Reservation>[])
          .add(reservation);
    }

    // Track appliances currently ON so we can reconcile stale warnings.
    final onIncidentKeys = <String>{};

    for (final lab in labs) {
      final labReservations = reservationsByLab[lab.id] ?? const <Reservation>[];
      final hasActiveSession = labReservations.any(
        (reservation) =>
            !reservation.startAt.isAfter(now) && reservation.endAt.isAfter(now),
      );
      final hasEndedSession =
          labReservations.any((reservation) => !reservation.endAt.isAfter(now));
      final shouldWarn = !hasActiveSession && hasEndedSession;

      final labState = simulation.stateFor(lab.id);
      for (final appliance in simulatedAppliances) {
        final applianceState = labState.appliance(appliance);
        if (!applianceState.isOn) continue;

        final turnedOnAt = applianceState.turnedOnAt ?? now;
        final key = sourceKey(
          labId: lab.id,
          appliance: appliance,
          turnedOnAt: turnedOnAt,
        );
        onIncidentKeys.add(key);

        if (!shouldWarn) continue;
        // Warn when a scheduled session has ended and no session is active.
        await _raiseWarning(
          lab: lab,
          appliance: appliance,
          turnedOnAt: turnedOnAt,
          actorId: actorId,
          now: now,
        );
      }
    }

    // Reconcile: resolve forgotten-simulation warnings whose appliance incident
    // is no longer active (appliance turned OFF or state replaced).
    for (final alert in openAlerts) {
      if (!isForgottenSimulationAlert(alert)) continue;
      if (onIncidentKeys.contains(alert.sourceKey)) continue;
      await _alerts.resolveByIdIfActive(
        alertId: alert.id,
        actorId: actorId,
        labId: alert.labId,
        details:
            '[Simulation] Appliance state no longer ON; warning auto-resolved.',
      );
    }
  }

  Future<void> _raiseWarning({
    required Lab lab,
    required SimDeviceKind appliance,
    required DateTime turnedOnAt,
    required String actorId,
    required DateTime now,
  }) async {
    final duration = now.difference(turnedOnAt);
    final labLabel = _labLabel(lab);
    final turnedOnText = _formatDateTime(turnedOnAt);
    final notificationText = _formatDateTime(now);
    final durationText = _formatDuration(duration.isNegative ? Duration.zero : duration);
    final applianceName = appliance.label;

    final title = '[Simulation] $applianceName left ON in $labLabel';
    final message =
        'Warning (simulated): $labLabel\'s scheduled session has ended, but the '
        '$applianceName is still ON. Please check and turn it OFF. '
        'Turned on: $turnedOnText. Duration of operation: $durationText. '
        'Notification: $notificationText.';

    await _alerts.raise(
      category: _category,
      severity: _severity,
      title: _clamp(title, 120),
      message: _clamp(message, 500),
      labId: lab.id,
      sourceKey: sourceKey(
        labId: lab.id,
        appliance: appliance,
        turnedOnAt: turnedOnAt,
      ),
      createdBy: actorId,
    );
  }

  /// Resolves the active forgotten-appliance warning for a specific simulated
  /// appliance incident (identified by its turn-on time), if one exists.
  Future<void> resolveForAppliance({
    required String labId,
    required SimDeviceKind appliance,
    required DateTime turnedOnAt,
    required String actorId,
    String labName = '',
  }) async {
    await _alerts.resolveByIdIfActive(
      alertId: alertId(
        labId: labId,
        appliance: appliance,
        turnedOnAt: turnedOnAt,
      ),
      actorId: actorId,
      labId: labId,
      details:
          '[Simulation] ${appliance.label} turned OFF${labName.trim().isEmpty ? '' : ' in $labName'}.',
    );
  }

  static bool isForgottenSimulationAlert(LabAlert alert) {
    if (alert.sourceKey.startsWith('$_sourcePrefix:')) return true;
    return alert.sourceKey.startsWith('sim_forgotten');
  }

  static String _labLabel(Lab lab) {
    final name = lab.displayName;
    final number = lab.number.trim();
    if (number.isEmpty) return name;
    return '$name (Lab $number)';
  }

  static String _formatDateTime(DateTime value) =>
      DateFormat('yyyy-MM-dd HH:mm').format(value);

  static String _formatDuration(Duration duration) {
    final minutes = duration.inMinutes;
    if (minutes < 60) return '$minutes min';
    final hours = duration.inHours;
    final remMinutes = minutes % 60;
    if (remMinutes == 0) return '${hours}h';
    return '${hours}h ${remMinutes}m';
  }

  static String _clamp(String value, int max) {
    final text = value.trim();
    return text.length <= max ? text : text.substring(0, max);
  }
}

final forgottenApplianceWatcherProvider = Provider<ForgottenApplianceWatcher>(
  (ref) => ForgottenApplianceWatcher(ref.watch(alertRepositoryProvider)),
);

/// Active (unresolved) forgotten-appliance warnings raised by simulation.
final activeForgottenSimulationAlertsProvider = Provider<List<LabAlert>>((ref) {
  final alerts = ref.watch(openAlertsProvider);
  return alerts
      .where(ForgottenApplianceWatcher.isForgottenSimulationAlert)
      .toList(growable: false);
});

/// Runs the forgotten-appliance simulation monitor while an admin/staff user has
/// the app open. Best-effort and UI-safe.
class ForgottenApplianceWatchRunner extends ConsumerStatefulWidget {
  const ForgottenApplianceWatchRunner({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<ForgottenApplianceWatchRunner> createState() =>
      _ForgottenApplianceWatchRunnerState();
}

class _ForgottenApplianceWatchRunnerState
    extends ConsumerState<ForgottenApplianceWatchRunner> {
  Timer? _timer;
  bool _running = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(minutes: 1), (_) => _tick());
    WidgetsBinding.instance.addPostFrameCallback((_) => _tick());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _tick() async {
    if (_running) return;
    final user = ref.read(currentUserProvider).valueOrNull;
    if (user == null || !user.isActive || (!user.isAdmin && !user.isStaff)) {
      return;
    }
    final labs = ref.read(visibleLabsProvider);
    final simulation = ref.read(deviceSimulationProvider);
    if (labs.isEmpty || !simulation.loaded) return;

    _running = true;
    try {
      await ref.read(forgottenApplianceWatcherProvider).evaluate(
            labs: labs,
            reservations: ref.read(reservationsProvider).valueOrNull ??
                const <Reservation>[],
            simulation: simulation,
            actorId: user.uid,
            now: DateTime.now(),
            openAlerts: ref.read(openAlertsProvider),
          );
    } catch (_) {
      // Detection/resolution is best-effort; failures must not interrupt UI.
    } finally {
      _running = false;
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
