import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/models/app_user.dart';
import '../../../shared/models/reservation.dart';
import '../../activity/data/activity_repository.dart';
import '../../alerts/data/forgotten_appliance_watcher.dart';
import '../../authentication/data/auth_repository.dart';
import '../../labs/data/lab_repository.dart';
import '../../notifications/data/notification_repository.dart';
import '../data/device_simulation_repository.dart';
import '../domain/device_control_labels.dart';

/// Client-side fallback auto-shutoff (no Cloud Functions on current plan).
///
/// Runs every [DeviceControlLabels.autoShutoffCheckInterval] while the app is
/// open (admin context). It is idempotent: it only turns OFF devices that are
/// currently ON, and the simulation controller ignores requests for devices
/// already in the requested state.
class AutoDeviceShutoffController {
  AutoDeviceShutoffController(this._ref) {
    _timer = Timer.periodic(
      DeviceControlLabels.autoShutoffCheckInterval,
      (_) => unawaited(checkNow()),
    );
    // Run once shortly after startup.
    Future<void>.delayed(const Duration(seconds: 5), checkNow);
  }

  final Ref _ref;
  Timer? _timer;
  bool _running = false;

  void dispose() => _timer?.cancel();

  Future<void> checkNow() async {
    if (_running) return;
    final user = _ref.read(currentUserProvider).valueOrNull;
    if (user == null || !user.isAdmin) return; // admin-only writes/rules
    _running = true;
    try {
      final labs = _ref.read(controllableLabsProvider);
      final sim = _ref.read(deviceSimulationProvider);
      final now = DateTime.now();
      for (final lab in labs) {
        final state = sim.stateFor(lab.id);
        for (final device in simulatedAppliances) {
          if (!state.isOn(device)) continue;
          final shouldOff = await _shouldTurnOff(
            labId: lab.id,
            device: device,
            turnedOnAt: state.turnedOnAt(device),
            now: now,
          );
          if (!shouldOff) continue;
          await _autoTurnOff(
            labId: lab.id,
            labName: lab.displayName,
            device: device,
            actor: user,
          );
        }
      }
    } catch (e) {
      debugPrint('[AutoShutoff] check failed: $e');
    } finally {
      _running = false;
    }
  }

  Future<bool> _shouldTurnOff({
    required String labId,
    required SimDeviceKind device,
    required DateTime? turnedOnAt,
    required DateTime now,
  }) async {
    final db = FirebaseFirestore.instance;
    final graceStart = now.subtract(DeviceControlLabels.autoShutoffGrace);
    final qs = await db
        .collection('reservations')
        .where('labId', isEqualTo: labId)
        .where('status', isEqualTo: ReservationStatus.approved.name)
        .where('endAt', isGreaterThan: Timestamp.fromDate(graceStart))
        .get();
    final reservations = qs.docs
        .map(Reservation.fromDoc)
        .where((r) => r.status == ReservationStatus.approved)
        .toList();

    final activeNow = reservations.where(
      (r) => !r.startAt.isAfter(now) && r.endAt.isAfter(now),
    );
    if (activeNow.isNotEmpty) return false;

    final ended = reservations
        .where((r) => !r.endAt.isAfter(now))
        .toList()
      ..sort((a, b) => b.endAt.compareTo(a.endAt));

    if (ended.isNotEmpty) {
      final last = ended.first;
      if (now.isBefore(last.endAt.add(DeviceControlLabels.autoShutoffGrace))) {
        return false;
      }
      final nextStartsSoon = reservations.any(
        (r) => r.startAt.isAfter(last.endAt) &&
            !r.startAt.isAfter(last.endAt.add(DeviceControlLabels.autoShutoffGrace)),
      );
      if (nextStartsSoon) return false;
      return true;
    }

    if (turnedOnAt == null) return true;
    return now.isAfter(turnedOnAt.add(DeviceControlLabels.autoShutoffGrace));
  }

  Future<void> _autoTurnOff({
    required String labId,
    required String labName,
    required SimDeviceKind device,
    required AppUser actor,
  }) async {
    final sim = _ref.read(deviceSimulationProvider.notifier);
    final before = _ref.read(deviceSimulationProvider).stateFor(labId);
    final prevTurnedOnAt = before.turnedOnAt(device);
    if (!before.isOn(device)) return;

    final changed = await sim.setDevice(
      labId: labId,
      labName: labName,
      device: device,
      turnOn: false,
      actorUid: 'system',
      actorName: 'System',
    );
    if (!changed) return;

    await _ref.read(activityRepositoryProvider).log(
          'auto_off',
          labId: labId,
          userName: 'System',
          userRole: 'system',
          resource: device == SimDeviceKind.light ? 'lights' : 'aircon',
          result: 'simulated',
          details:
              'System automatically turned OFF $labName ${device.label} ${DeviceControlLabels.autoOffReason}',
        );

    final notif = _ref.read(notificationRepositoryProvider);
    await notif.notifyAdmins(
      title: '$labName ${device.label} auto turned off',
      body: DeviceControlLabels.autoTurnedOffMessage(
        labName: labName,
        deviceLabel: device.label,
      ),
      type: 'device_auto_off',
      labId: labId,
      actorId: 'system',
    );

    try {
      final db = FirebaseFirestore.instance;
      final now = DateTime.now();
      final graceStart = now.subtract(DeviceControlLabels.autoShutoffGrace);
      final qs = await db
          .collection('reservations')
          .where('labId', isEqualTo: labId)
          .where('status', isEqualTo: ReservationStatus.approved.name)
          .where('endAt', isGreaterThan: Timestamp.fromDate(graceStart))
          .get();
      final ended = qs.docs
          .map(Reservation.fromDoc)
          .where((r) => !r.endAt.isAfter(now))
          .toList();
      final notified = <String>{};
      for (final r in ended) {
        if (r.instructorId.isEmpty || !notified.add(r.instructorId)) continue;
        await notif.notifyUser(
          userId: r.instructorId,
          title: '$labName ${device.label} auto turned off',
          body: DeviceControlLabels.autoTurnedOffMessage(
            labName: labName,
            deviceLabel: device.label,
          ),
          type: 'device_auto_off',
          reservationId: r.id,
          labId: labId,
          actorId: 'system',
        );
      }
    } catch (e) {
      debugPrint('[AutoShutoff] notify instructor failed: $e');
    }

    if (prevTurnedOnAt != null) {
      try {
        await _ref.read(forgottenApplianceWatcherProvider).resolveForAppliance(
              labId: labId,
              appliance: device,
              turnedOnAt: prevTurnedOnAt,
              actorId: 'system',
              labName: labName,
            );
      } catch (_) {}
    }
  }
}

final autoDeviceShutoffProvider = Provider<AutoDeviceShutoffController>((ref) {
  final controller = AutoDeviceShutoffController(ref);
  ref.onDispose(controller.dispose);
  return controller;
});
