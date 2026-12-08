import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/errors/firestore_errors.dart';
import '../../../shared/models/app_notification.dart';
import '../../../shared/models/lab_alert.dart';
import '../../alerts/data/alert_repository.dart';
import '../../authentication/data/auth_repository.dart';
import '../../labs/data/lab_repository.dart';
import '../../scheduling/data/reservation_repository.dart';

/// Read state lives under the user's own document. Reservation/account events
/// are stored as targeted notification records; alerts/upcoming reservations are
/// also derived so the notification center works even without FCM delivery.
class NotificationRepository {
  NotificationRepository(this._db);

  final FirebaseFirestore _db;

  CollectionReference<Map<String, dynamic>> get _items =>
      _db.collection('notifications');

  Stream<Set<String>> watchReadKeys(String uid) => _db
      .collection('users')
      .doc(uid)
      .collection('notificationReads')
      .snapshots()
      .map((snapshot) => snapshot.docs.map((doc) => doc.id).toSet());

  Stream<List<AppNotification>> watchTargeted(String uid, {int limit = 100}) {
    return _items
        .where('recipientId', isEqualTo: uid)
        .orderBy('createdAt', descending: true)
        .limit(limit)
        .snapshots()
        .map((snapshot) => snapshot.docs
            .map(_fromDoc)
            .whereType<AppNotification>()
            .toList(growable: false));
  }

  Stream<List<AppNotification>> watchRoleTargeted(String role, {int limit = 100}) {
    return _items
        .where('recipientRole', isEqualTo: role)
        .orderBy('createdAt', descending: true)
        .limit(limit)
        .snapshots()
        .map((snapshot) => snapshot.docs
            .map(_fromDoc)
            .whereType<AppNotification>()
            .toList(growable: false));
  }

  Future<void> markRead(String uid, String key) async {
    try {
      await _db
          .doc('users/$uid/notificationReads/${_docId(key)}')
          .set(<String, dynamic>{
        'notificationKey': key,
        'readAt': FieldValue.serverTimestamp(),
      });
    } catch (error) {
      throw mapFirestoreError(
        error,
        fallback: 'Could not mark the notification as read.',
      );
    }
  }

  Future<void> markAllRead(String uid, Iterable<String> keys) async {
    final batch = _db.batch();
    for (final key in keys) {
      batch.set(
        _db.doc('users/$uid/notificationReads/${_docId(key)}'),
        <String, dynamic>{
          'notificationKey': key,
          'readAt': FieldValue.serverTimestamp(),
        },
      );
    }
    try {
      await batch.commit();
    } catch (error) {
      throw mapFirestoreError(
        error,
        fallback: 'Could not mark notifications as read.',
      );
    }
  }

  Future<void> notifyUser({
    required String userId,
    required String title,
    required String body,
    required String type,
    String? reservationId,
    String? labId,
    String? actorId,
  }) async {
    if (userId.trim().isEmpty) return;
    await _create(
      recipientId: userId,
      title: title,
      body: body,
      type: type,
      reservationId: reservationId,
      labId: labId,
      actorId: actorId,
    );
  }

  Future<void> notifyAdmins({
    required String title,
    required String body,
    required String type,
    String? reservationId,
    String? labId,
    String? actorId,
  }) async {
    await _create(
      recipientId: '',
      recipientRole: 'admin',
      title: title,
      body: body,
      type: type,
      reservationId: reservationId,
      labId: labId,
      actorId: actorId,
    );
  }

  Future<void> notifyAssignedStaff({
    required String labId,
    required String title,
    required String body,
    required String type,
    String? reservationId,
    String? actorId,
  }) async {
    if (labId.trim().isEmpty) return;
    final staff = await _db
        .collection('users')
        .where('role', isEqualTo: 'staff')
        .where('status', isEqualTo: 'active')
        .where('assignedLabIds', arrayContains: labId)
        .get();
    for (final doc in staff.docs) {
      if (doc.id == actorId) continue;
      await _create(
        recipientId: doc.id,
        title: title,
        body: body,
        type: type,
        reservationId: reservationId,
        labId: labId,
        actorId: actorId,
      );
    }
  }

  Future<void> _create({
    required String recipientId,
    required String title,
    required String body,
    required String type,
    String recipientRole = '',
    String? reservationId,
    String? labId,
    String? actorId,
  }) async {
    try {
      await _items.add(<String, dynamic>{
        'recipientId': recipientId,
        'recipientRole': recipientRole,
        'title': title.trim(),
        'body': body.trim(),
        'type': type,
        'reservationId': reservationId ?? '',
        'labId': labId ?? '',
        'actorId': actorId ?? '',
        'createdAt': FieldValue.serverTimestamp(),
      });
    } catch (_) {
      // Notification delivery should not block the main reservation action.
    }
  }

  static AppNotification? _fromDoc(QueryDocumentSnapshot<Map<String, dynamic>> doc) {
    final data = doc.data();
    final title = (data['title'] as String? ?? '').trim();
    final body = (data['body'] as String? ?? '').trim();
    if (title.isEmpty && body.isEmpty) return null;
    final type = (data['type'] as String? ?? '').trim();
    final category = switch (type) {
      'reservation_pending' ||
      'reservation_approved' ||
      'reservation_rejected' ||
      'reservation_cancelled' ||
      'reservation_approved_staff' =>
        NotificationCategory.reservations,
      _ => NotificationCategory.system,
    };
    final route = switch (type) {
      'reservation_approved_staff' => '/schedule',
      'reservation_pending' => '/schedule',
      'reservation_approved' || 'reservation_rejected' || 'reservation_cancelled' => '/schedule',
      _ => '/notifications',
    };
    final severity = switch (type) {
      'reservation_rejected' => AlertSeverity.warning,
      'reservation_pending' => AlertSeverity.info,
      'reservation_approved' || 'reservation_approved_staff' => AlertSeverity.info,
      _ => AlertSeverity.info,
    };
    final createdAt = data['createdAt'] is Timestamp
        ? (data['createdAt'] as Timestamp).toDate()
        : null;
    return AppNotification(
      key: 'doc:${doc.id}',
      category: category,
      title: title.isEmpty ? 'Notification' : title,
      body: body,
      createdAt: createdAt,
      route: route,
      severity: severity,
      labLabel: (data['labName'] as String? ?? '').trim(),
    );
  }

  static String _docId(String key) => key.replaceAll('/', '_');
}

final notificationRepositoryProvider = Provider<NotificationRepository>(
  (ref) => NotificationRepository(FirebaseFirestore.instance),
);

final notificationReadKeysProvider = StreamProvider<Set<String>>((ref) {
  final user = ref.watch(currentUserProvider).valueOrNull;
  if (user == null) return Stream.value(const <String>{});
  return ref.watch(notificationRepositoryProvider).watchReadKeys(user.uid);
});

final targetedNotificationsProvider = StreamProvider<List<AppNotification>>((ref) {
  final user = ref.watch(currentUserProvider).valueOrNull;
  if (user == null) return Stream.value(const <AppNotification>[]);
  return ref.watch(notificationRepositoryProvider).watchTargeted(user.uid);
});

final roleNotificationsProvider = StreamProvider<List<AppNotification>>((ref) {
  final user = ref.watch(currentUserProvider).valueOrNull;
  if (user == null || !user.isAdmin) return Stream.value(const <AppNotification>[]);
  return ref.watch(notificationRepositoryProvider).watchRoleTargeted('admin');
});

final notificationsProvider = Provider<List<AppNotification>>((ref) {
  final user = ref.watch(currentUserProvider).valueOrNull;
  if (user == null) return const [];

  final alerts = ref.watch(openAlertsProvider);
  final reservations = ref.watch(visibleReservationsProvider);
  final labsById = ref.watch(labsByIdProvider);
  final now = DateTime.now();
  final upcoming = reservations
      .where((reservation) =>
          reservation.status.isUpcoming && reservation.endAt.isAfter(now))
      .map(
        (reservation) => (
          id: reservation.id,
          labName: reservation.labName,
          startAt: reservation.startAt,
        ),
      );

  final derived = NotificationBuilder.build(
    alerts: alerts,
    upcomingReservations: upcoming,
    accountNeedsAttention: user.statusNote != null,
    accountMessage: user.statusNote,
    now: now,
    labLabelForId: (labId) => labsById[labId]?.displayName ?? labId,
  );

  final targeted = ref.watch(targetedNotificationsProvider).valueOrNull ?? const <AppNotification>[];
  final roleTargeted = ref.watch(roleNotificationsProvider).valueOrNull ?? const <AppNotification>[];

  // Merge targeted + derived, dedupe by key.
  final byKey = <String, AppNotification>{};
  for (final item in targeted) {
    byKey[item.key] = item;
  }
  for (final item in roleTargeted) {
    // Skip notifications created by the same admin action if they also see it as role target.
    byKey[item.key] = item;
  }
  for (final item in derived) {
    byKey.putIfAbsent(item.key, () => item);
  }
  final merged = byKey.values.toList()
    ..sort((a, b) {
      final at = a.createdAt;
      final bt = b.createdAt;
      if (at == null && bt == null) return 0;
      if (at == null) return 1;
      if (bt == null) return -1;
      return bt.compareTo(at);
    });
  return merged;
});

final unreadNotificationCountProvider = Provider<int>((ref) {
  final read = ref.watch(notificationReadKeysProvider).valueOrNull ??
      const <String>{};
  final items = ref.watch(notificationsProvider);
  return items.where((item) => !read.contains(item.key)).length;
});
