import 'package:cloud_firestore/cloud_firestore.dart';

/// One append-only entry from the `activity` collection.
class ActivityEntry {
  const ActivityEntry({
    required this.id,
    required this.userId,
    required this.action,
    this.userName,
    this.userRole,
    this.labId,
    this.resource,
    this.result,
    this.details,
    this.timestamp,
  });

  final String id;
  final String userId;
  final String action;
  final String? userName;
  final String? userRole;
  final String? labId;
  final String? resource;
  final String? result;
  final String? details;
  final DateTime? timestamp;

  factory ActivityEntry.fromDoc(
    DocumentSnapshot<Map<String, dynamic>> doc,
  ) {
    final data = doc.data() ?? const <String, dynamic>{};
    final ts = data['timestamp'];
    String? str(String key) => data[key] is String ? data[key] as String : null;
    return ActivityEntry(
      id: doc.id,
      userId: str('userId') ?? '',
      action: str('action') ?? 'unknown',
      userName: str('userName'),
      userRole: str('userRole'),
      labId: str('labId'),
      resource: str('resource'),
      result: str('result'),
      details: str('details'),
      timestamp: ts is Timestamp ? ts.toDate() : null,
    );
  }
}
