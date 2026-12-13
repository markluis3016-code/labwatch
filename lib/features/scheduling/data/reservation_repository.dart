import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/errors/app_failure.dart';
import '../../../shared/errors/firestore_errors.dart';
import '../../../shared/models/app_user.dart';
import '../../../shared/models/lab.dart';
import '../../../shared/models/reservation.dart';
import '../../activity/data/activity_repository.dart';
import '../../authentication/data/auth_repository.dart';
import '../../notifications/data/notification_repository.dart';

class ReservationRepository {
  ReservationRepository(this._db, this._activity, this._notifications);

  final FirebaseFirestore _db;
  final ActivityRepository _activity;
  final NotificationRepository _notifications;

  CollectionReference<Map<String, dynamic>> get _reservations =>
      _db.collection('reservations');

  Stream<List<Reservation>> watchAll({int limit = 300}) => _reservations
      .orderBy('startAt', descending: true)
      .limit(limit)
      .snapshots()
      .map((snapshot) =>
          snapshot.docs.map(Reservation.fromDoc).toList(growable: false));

  Stream<List<Reservation>> watchMine(String uid, {int limit = 150}) =>
      _reservations
          .where('instructorId', isEqualTo: uid)
          .orderBy('startAt', descending: true)
          .limit(limit)
          .snapshots()
          .map((snapshot) =>
              snapshot.docs.map(Reservation.fromDoc).toList(growable: false));

  Stream<List<Reservation>> watchApproved({int limit = 300}) => _reservations
      .where('status', isEqualTo: ReservationStatus.approved.name)
      .orderBy('startAt', descending: true)
      .limit(limit)
      .snapshots()
      .map((snapshot) =>
          snapshot.docs.map(Reservation.fromDoc).toList(growable: false));

  /// Active reservations for availability checks (approved + pending only).
  /// No range/orderBy composite index required; overlap is computed in Dart.
  Stream<List<Reservation>> watchAvailabilityCandidates({int limit = 500}) =>
      watchAvailabilityCandidatesStatic(db: _db, limit: limit);

  static Stream<List<Reservation>> watchAvailabilityCandidatesStatic({
    FirebaseFirestore? db,
    int limit = 500,
  }) {
    final firestore = db ?? FirebaseFirestore.instance;
    return firestore
        .collection('reservations')
        .where('status', whereIn: [
          ReservationStatus.approved.name,
          ReservationStatus.pending.name,
        ])
        .limit(limit)
        .snapshots()
        .map((snapshot) =>
            snapshot.docs.map(Reservation.fromDoc).toList(growable: false));
  }

  /// Month query uses a single range filter on startAt (no composite index).
  /// Role/lab/status visibility is applied in Dart; reservation reads are
  /// allowed for active users by Firestore rules and monthly volume is small.
  Stream<List<Reservation>> watchMonth(DateTime month, {int limit = 500}) {
    final start = DateTime(month.year, month.month);
    final end = DateTime(month.year, month.month + 1);
    return _reservations
        .where('startAt', isGreaterThanOrEqualTo: Timestamp.fromDate(start))
        .where('startAt', isLessThan: Timestamp.fromDate(end))
        .orderBy('startAt')
        .limit(limit)
        .snapshots()
        .map((snapshot) =>
            snapshot.docs.map(Reservation.fromDoc).toList(growable: false));
  }

  Future<Reservation> create({
    required Lab lab,
    required AppUser actor,
    required DateTime start,
    required DateTime end,
    required String title,
    required String purpose,
    String remarks = '',
    String subjectId = '',
  }) async {
    if (!actor.isInstructor && !actor.isAdmin) {
      throw const AppFailure('Only instructors or administrators can submit laboratory reservations.');
    }

    final now = DateTime.now();
    final windowError = ReservationValidator.validateWindow(
      start: start,
      end: end,
      now: now,
    );
    if (windowError != null) throw AppFailure(windowError);
    final detailError = ReservationValidator.validateDetails(
      title: title,
      purpose: purpose,
      labId: lab.id,
      remarks: remarks,
    );
    if (detailError != null) throw AppFailure(detailError);
    if (remarks.trim().length > 500) {
      throw const AppFailure('Keep remarks under 500 characters.');
    }
    if (!lab.status.canBeReserved) {
      throw AppFailure(
        '${lab.displayName} is ${lab.status.label.toLowerCase()} and cannot be '
        'reserved right now.',
      );
    }

    final status = actor.isInstructor
        ? ReservationStatus.pending
        : ReservationStatus.approved;
    final ref = _reservations.doc();
    final actorName = actor.displayName.isEmpty ? actor.email : actor.displayName;

    try {
      final candidates = await _candidates(labId: lab.id, start: start, end: end);
      await _db.runTransaction((transaction) async {
        final conflict = await _conflictInTransaction(
          transaction,
          candidates: candidates,
          labId: lab.id,
          start: start,
          end: end,
        );
        if (conflict != null) {
          throw AppFailure(
            'That time overlaps an existing reservation '
            '(${_range(conflict.startAt, conflict.endAt)}). Choose another slot.',
          );
        }
        transaction.set(ref, <String, dynamic>{
          'reservationId': ref.id,
          'labId': lab.id,
          'laboratoryId': lab.id,
          'labName': lab.displayName,
          'laboratoryName': lab.displayName,
          'title': title.trim(),
          'subjectId': subjectId.trim(),
          'purpose': purpose.trim(),
          'remarks': remarks.trim(),
          'instructorId': actor.uid,
          'instructorName': actorName,
          'reservationDate': Timestamp.fromDate(DateTime(start.year, start.month, start.day)),
          'startAt': Timestamp.fromDate(start),
          'endAt': Timestamp.fromDate(end),
          'startTime': _timeLabel(start),
          'endTime': _timeLabel(end),
          'status': status.name,
          'createdAt': FieldValue.serverTimestamp(),
          'updatedAt': FieldValue.serverTimestamp(),
          if (status == ReservationStatus.approved) ...{
            'reviewedBy': actor.uid,
            'reviewerName': actorName,
            'reviewedAt': FieldValue.serverTimestamp(),
            'decidedBy': actor.uid,
            'decisionNote': 'Created by ${actor.role.label.toLowerCase()}.',
            'rejectionReason': '',
          },
        });
      });
    } catch (error) {
      if (error is FirebaseException && error.code == 'permission-denied') {
        throw const AppFailure(
          'You do not have permission to create this reservation. Make sure your account is active and approved by an administrator.',
        );
      }
      throw mapFirestoreError(
        error,
        fallback: 'Could not create the reservation.',
      );
    }

    await _activity.log(
      'reservation_created',
      labId: lab.id,
      userName: actorName,
      userRole: actor.role.name,
      resource: 'reservation',
      result: 'success',
      details: '${lab.displayName}: ${_range(start, end)} (${status.label})',
    );

    if (status == ReservationStatus.pending) {
      await _notifications.notifyAdmins(
        title: 'New reservation request',
        body: 'New laboratory reservation request from $actorName for ${lab.displayName}.',
        type: 'reservation_pending',
        reservationId: ref.id,
        labId: lab.id,
        actorId: actor.uid,
      );
    }

    return Reservation(
      id: ref.id,
      labId: lab.id,
      labName: lab.displayName,
      title: title.trim(),
      instructorId: actor.uid,
      instructorName: actorName,
      startAt: start,
      endAt: end,
      status: status,
      purpose: purpose.trim(),
      remarks: remarks.trim(),
      subjectId: subjectId.trim(),
      reviewerName: status == ReservationStatus.approved ? actorName : null,
      reviewedBy: status == ReservationStatus.approved ? actor.uid : null,
      decidedBy: status == ReservationStatus.approved ? actor.uid : null,
    );
  }

  Future<void> approve(Reservation reservation, AppUser actor) async {
    if (!actor.isAdmin) {
      throw const AppFailure('Only administrators can approve reservation requests.');
    }
    if (reservation.status != ReservationStatus.pending) {
      throw const AppFailure('Only pending reservations can be approved.');
    }
    final actorName = actor.displayName.isEmpty ? actor.email : actor.displayName;
    try {
      final candidates = await _candidates(
        labId: reservation.labId,
        start: reservation.startAt,
        end: reservation.endAt,
      );
      await _db.runTransaction((transaction) async {
        final labSnapshot =
            await transaction.get(_db.doc('labs/${reservation.labId}'));
        if (!labSnapshot.exists) {
          throw const AppFailure('The laboratory no longer exists.');
        }
        final lab = Lab.fromDoc(labSnapshot);
        if (!lab.status.canBeReserved) {
          throw AppFailure(
            '${lab.displayName} is ${lab.status.label.toLowerCase()} and cannot '
            'be approved right now.',
          );
        }
        final conflict = await _conflictInTransaction(
          transaction,
          candidates: candidates,
          labId: reservation.labId,
          start: reservation.startAt,
          end: reservation.endAt,
          ignoreId: reservation.id,
        );
        if (conflict != null) {
          throw AppFailure(
            'This slot now overlaps another reservation '
            '(${_range(conflict.startAt, conflict.endAt)}). Ask the instructor '
            'to rebook.',
          );
        }
        transaction.update(
          _reservations.doc(reservation.id),
          <String, dynamic>{
            'status': ReservationStatus.approved.name,
            'reviewedBy': actor.uid,
            'reviewerName': actorName,
            'reviewedAt': FieldValue.serverTimestamp(),
            'decidedBy': actor.uid,
            'decisionNote': '',
            'rejectionReason': '',
            'updatedAt': FieldValue.serverTimestamp(),
          },
        );
      });
    } catch (error) {
      if (error is FirebaseException && error.code == 'permission-denied') {
        throw const AppFailure(
          'Only an active administrator can approve reservations.',
        );
      }
      throw mapFirestoreError(
        error,
        fallback: 'Could not approve the reservation.',
      );
    }
    await _activity.log(
      'reservation_approved',
      labId: reservation.labId,
      userName: actorName,
      userRole: actor.role.name,
      resource: 'reservation',
      result: 'success',
      details:
          '${reservation.labName}: ${_range(reservation.startAt, reservation.endAt)}',
    );
    await _notifications.notifyUser(
      userId: reservation.instructorId,
      title: 'Reservation approved',
      body: 'Your reservation for ${reservation.labName} has been approved.',
      type: 'reservation_approved',
      reservationId: reservation.id,
      labId: reservation.labId,
      actorId: actor.uid,
    );
    await _notifications.notifyAssignedStaff(
      labId: reservation.labId,
      title: 'Approved laboratory reservation',
      body: '${reservation.labName} is reserved by ${reservation.instructorName} on ${_range(reservation.startAt, reservation.endAt)}.',
      type: 'reservation_approved_staff',
      reservationId: reservation.id,
      actorId: actor.uid,
    );
  }

  Future<void> reject(
    Reservation reservation,
    AppUser actor, {
    String reason = '',
  }) async {
    if (!actor.isAdmin) {
      throw const AppFailure('Only administrators can reject reservation requests.');
    }
    if (reservation.status != ReservationStatus.pending) {
      throw const AppFailure('Only pending reservations can be rejected.');
    }
    final cleanReason = reason.trim();
    if (cleanReason.isEmpty) {
      throw const AppFailure('Please provide a reason when rejecting a reservation.');
    }
    if (cleanReason.length > 300) {
      throw const AppFailure('Keep the rejection reason under 300 characters.');
    }
    final actorName = actor.displayName.isEmpty ? actor.email : actor.displayName;
    try {
      await _db.doc('reservations/${reservation.id}').update(
        <String, dynamic>{
          'status': ReservationStatus.rejected.name,
          'reviewedBy': actor.uid,
          'reviewerName': actorName,
          'reviewedAt': FieldValue.serverTimestamp(),
          'decidedBy': actor.uid,
          'decisionNote': cleanReason,
          'rejectionReason': cleanReason,
          'updatedAt': FieldValue.serverTimestamp(),
        },
      );
    } catch (error) {
      if (error is FirebaseException && error.code == 'permission-denied') {
        throw const AppFailure(
          'Only an active administrator can reject reservations.',
        );
      }
      throw mapFirestoreError(
        error,
        fallback: 'Could not reject the reservation.',
      );
    }
    await _activity.log(
      'reservation_rejected',
      labId: reservation.labId,
      userName: actorName,
      userRole: actor.role.name,
      resource: 'reservation',
      result: 'success',
      details: '${reservation.labName}: ${_range(reservation.startAt, reservation.endAt)} — $cleanReason',
    );
    await _notifications.notifyUser(
      userId: reservation.instructorId,
      title: 'Reservation rejected',
      body: 'Your reservation for ${reservation.labName} has been rejected. Reason: $cleanReason',
      type: 'reservation_rejected',
      reservationId: reservation.id,
      labId: reservation.labId,
      actorId: actor.uid,
    );
  }

  Future<void> cancel(Reservation reservation, AppUser actor) async {
    if (reservation.status == ReservationStatus.completed ||
        reservation.status == ReservationStatus.cancelled ||
        reservation.status == ReservationStatus.rejected) {
      throw const AppFailure('This reservation can no longer be cancelled.');
    }
    final isOwner = reservation.instructorId == actor.uid;
    if (actor.isInstructor && !isOwner) {
      throw const AppFailure('You can only cancel your own reservations.');
    }
    if (actor.isInstructor && reservation.status != ReservationStatus.pending) {
      throw const AppFailure('Instructors can cancel only pending reservation requests.');
    }
    if (!isOwner && !actor.isAdmin) {
      throw const AppFailure('Only the owner or an administrator can cancel this reservation.');
    }

    final actorName = actor.displayName.isEmpty ? actor.email : actor.displayName;
    try {
      await _db.doc('reservations/${reservation.id}').update(
        <String, dynamic>{
          'status': ReservationStatus.cancelled.name,
          'decisionNote': 'Cancelled by $actorName.',
          'updatedAt': FieldValue.serverTimestamp(),
        },
      );
    } catch (error) {
      throw mapFirestoreError(
        error,
        fallback: 'Could not cancel the reservation.',
      );
    }
    await _activity.log(
      'reservation_cancelled',
      labId: reservation.labId,
      userName: actorName,
      userRole: actor.role.name,
      resource: 'reservation',
      result: 'success',
      details: '${reservation.labName} ${_range(reservation.startAt, reservation.endAt)}',
    );
    if (actor.uid != reservation.instructorId) {
      await _notifications.notifyUser(
        userId: reservation.instructorId,
        title: 'Reservation cancelled',
        body: 'Your reservation for ${reservation.labName} has been cancelled.',
        type: 'reservation_cancelled',
        reservationId: reservation.id,
        labId: reservation.labId,
        actorId: actor.uid,
      );
    }
  }

  Future<void> complete(Reservation reservation, AppUser actor) async {
    if (!actor.isAdmin) {
      throw const AppFailure('Only administrators can mark reservations as completed.');
    }
    if (!reservation.status.blocksSlot) {
      throw const AppFailure('Only pending or approved reservations can be completed.');
    }
    final actorName = actor.displayName.isEmpty ? actor.email : actor.displayName;
    try {
      await _db.doc('reservations/${reservation.id}').update(
        <String, dynamic>{
          'status': ReservationStatus.completed.name,
          'reviewedBy': actor.uid,
          'reviewerName': actorName,
          'reviewedAt': FieldValue.serverTimestamp(),
          'decidedBy': actor.uid,
          'updatedAt': FieldValue.serverTimestamp(),
        },
      );
    } catch (error) {
      throw mapFirestoreError(
        error,
        fallback: 'Could not complete the reservation.',
      );
    }
    await _activity.log(
      'reservation_completed',
      labId: reservation.labId,
      userName: actorName,
      userRole: actor.role.name,
      resource: 'reservation',
      result: 'success',
      details: reservation.labName,
    );
  }

  Future<List<Reservation>> findOverlappingPending({
    required String labId,
    required DateTime start,
    required DateTime end,
    String? ignoreId,
  }) async {
    final candidates = await _candidates(labId: labId, start: start, end: end);
    return candidates
        .map(Reservation.fromDoc)
        .where((r) =>
            r.status == ReservationStatus.pending &&
            (ignoreId == null || r.id != ignoreId) &&
            r.overlaps(start, end))
        .toList(growable: false);
  }

  Future<List<QueryDocumentSnapshot<Map<String, dynamic>>>> _candidates({
    required String labId,
    required DateTime start,
    required DateTime end,
  }) async {
    final snapshot = await _reservations
        .where('labId', isEqualTo: labId)
        .where(
          'startAt',
          isGreaterThanOrEqualTo: Timestamp.fromDate(
            start.subtract(ReservationValidator.maxDuration),
          ),
        )
        .where('startAt', isLessThanOrEqualTo: Timestamp.fromDate(end))
        .get();
    return snapshot.docs;
  }

  Future<Reservation?> _conflictInTransaction(
    Transaction transaction, {
    required List<QueryDocumentSnapshot<Map<String, dynamic>>> candidates,
    required String labId,
    required DateTime start,
    required DateTime end,
    String? ignoreId,
  }) async {
    final existing = <Reservation>[];
    for (final doc in candidates) {
      final snapshot = await transaction.get(doc.reference);
      if (!snapshot.exists) continue;
      existing.add(Reservation.fromDoc(snapshot));
    }
    return ReservationValidator.findConflict(
      existing: existing,
      labId: labId,
      start: start,
      end: end,
      ignoreId: ignoreId,
    );
  }

  static String _timeLabel(DateTime value) {
    final hour = value.hour % 12 == 0 ? 12 : value.hour % 12;
    final minute = value.minute.toString().padLeft(2, '0');
    final suffix = value.hour >= 12 ? 'PM' : 'AM';
    return '$hour:$minute $suffix';
  }

  static String _range(DateTime start, DateTime end) {
    String two(int value) => value.toString().padLeft(2, '0');
    final sameDay = start.year == end.year &&
        start.month == end.month &&
        start.day == end.day;
    final date = '${start.year}-${two(start.month)}-${two(start.day)}';
    final from = '${two(start.hour)}:${two(start.minute)}';
    final to = '${two(end.hour)}:${two(end.minute)}';
    return sameDay ? '$date $from–$to' : '$date $from – ${two(end.month)}/${two(end.day)} $to';
  }
}

final reservationRepositoryProvider = Provider<ReservationRepository>(
  (ref) => ReservationRepository(
    FirebaseFirestore.instance,
    ref.watch(activityRepositoryProvider),
    ref.watch(notificationRepositoryProvider),
  ),
);

final reservationsProvider = StreamProvider<List<Reservation>>(
  (ref) => ref.watch(reservationRepositoryProvider).watchAll(),
);

final myReservationsProvider = StreamProvider<List<Reservation>>((ref) {
  final user = ref.watch(currentUserProvider).valueOrNull;
  if (user == null) return Stream.value(const <Reservation>[]);
  return ref.watch(reservationRepositoryProvider).watchMine(user.uid);
});

final approvedReservationsProvider = StreamProvider<List<Reservation>>(
  (ref) => ref.watch(reservationRepositoryProvider).watchApproved(),
);

final monthReservationsProvider =
    StreamProvider.family<List<Reservation>, DateTime>((ref, month) {
  final key = DateTime(month.year, month.month);
  return ref.watch(reservationRepositoryProvider).watchMonth(key);
});

final upcomingReservationsProvider = Provider<List<Reservation>>((ref) {
  final reservations =
      ref.watch(reservationsProvider).valueOrNull ?? const <Reservation>[];
  final now = DateTime.now();
  final upcoming = reservations
      .where((reservation) =>
          reservation.status.isUpcoming && reservation.endAt.isAfter(now))
      .toList(growable: false)
    ..sort((a, b) => a.startAt.compareTo(b.startAt));
  return upcoming;
});

final pendingReservationsProvider = Provider<List<Reservation>>((ref) {
  final reservations =
      ref.watch(reservationsProvider).valueOrNull ?? const <Reservation>[];
  return reservations
      .where((reservation) => reservation.status == ReservationStatus.pending)
      .toList(growable: false);
});

final visibleReservationsProvider = Provider<List<Reservation>>((ref) {
  final user = ref.watch(currentUserProvider).valueOrNull;
  if (user == null) return const [];
  if (user.isAdmin) {
    return ref.watch(reservationsProvider).valueOrNull ?? const [];
  }
  if (user.isStaff) {
    final approved = ref.watch(approvedReservationsProvider).valueOrNull ?? const <Reservation>[];
    final assigned = user.assignedLabIds.toSet();
    if (assigned.isEmpty) return const [];
    return approved.where((r) => assigned.contains(r.labId)).toList(growable: false);
  }
  return ref.watch(myReservationsProvider).valueOrNull ?? const [];
});

final staffApprovedReservationsProvider = Provider<List<Reservation>>((ref) {
  final user = ref.watch(currentUserProvider).valueOrNull;
  final approved = ref.watch(approvedReservationsProvider).valueOrNull ?? const <Reservation>[];
  if (user == null || !user.isStaff) return const [];
  final assigned = user.assignedLabIds.toSet();
  if (assigned.isEmpty) return const [];
  final items = approved.where((r) => assigned.contains(r.labId)).toList(growable: false)
    ..sort((a, b) => a.startAt.compareTo(b.startAt));
  return items;
});
