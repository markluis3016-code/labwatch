import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:labwatch/shared/models/app_user.dart';

AppUser user({
  UserRole role = UserRole.instructor,
  AccountStatus status = AccountStatus.active,
  bool canControlDevices = false,
  List<String> assignedLabIds = const [],
  String displayName = 'Demo Instructor',
  String email = 'instructor@labwatch.demo',
}) {
  return AppUser(
    uid: 'uid-1',
    email: email,
    displayName: displayName,
    role: role,
    status: status,
    canControlDevices: canControlDevices,
    assignedLabIds: assignedLabIds,
  );
}

void main() {
  group('role and status parsing', () {
    test('known values parse', () {
      expect(UserRole.parse('admin'), UserRole.admin);
      expect(UserRole.parse('staff'), UserRole.staff);
      expect(UserRole.parse('instructor'), UserRole.instructor);
      expect(AccountStatus.parse('active'), AccountStatus.active);
      expect(AccountStatus.parse('pending'), AccountStatus.pending);
      expect(AccountStatus.parse('disabled'), AccountStatus.disabled);
    });

    test('unknown or missing status always falls back to disabled', () {
      expect(AccountStatus.parse(null), AccountStatus.disabled);
      expect(AccountStatus.parse('approved'), AccountStatus.disabled);
      expect(AccountStatus.parse(''), AccountStatus.disabled);
    });

    test('unknown role in a document falls back to the least privileged role', () async {
      final db = FakeFirebaseFirestore();
      await db.doc('users/u1').set(<String, dynamic>{
        'email': 'user@example.com',
        'displayName': 'Unknown Role',
      });
      final snapshot = await db.doc('users/u1').get();
      final parsed = AppUser.fromDoc(snapshot);

      expect(parsed.role, UserRole.instructor);
      expect(parsed.hasKnownRole, isFalse);
      expect(parsed.status, AccountStatus.disabled);
      expect(parsed.isActive, isFalse);
    });
  });

  group('fromDoc', () {
    test('reads a complete profile and Timestamp createdAt', () async {
      final created = DateTime.utc(2026, 1, 2, 3, 4, 5);
      final db = FakeFirebaseFirestore();
      await db.doc('users/u2').set(<String, dynamic>{
        'email': 'staff@labwatch.demo',
        'displayName': 'Demo Staff',
        'phone': '+63 900 000 0002',
        'role': 'staff',
        'status': 'active',
        'canControlDevices': true,
        'assignedLabIds': ['lab-1', 42, 'lab-2'],
        'createdAt': Timestamp.fromDate(created),
      });

      final parsed = AppUser.fromDoc(await db.doc('users/u2').get());

      expect(parsed.uid, 'u2');
      expect(parsed.email, 'staff@labwatch.demo');
      expect(parsed.displayName, 'Demo Staff');
      expect(parsed.phone, '+63 900 000 0002');
      expect(parsed.role, UserRole.staff);
      expect(parsed.status, AccountStatus.active);
      expect(parsed.canControlDevices, isTrue);
      expect(parsed.assignedLabIds, ['lab-1', 'lab-2']);
      expect(parsed.createdAt!.toUtc(), created);
    });

    test('falls back to the legacy fullName field', () async {
      final db = FakeFirebaseFirestore();
      await db.doc('users/u3').set(<String, dynamic>{
        'email': 'legacy@example.com',
        'fullName': 'Legacy Name',
        'role': 'staff',
        'status': 'active',
      });

      final parsed = AppUser.fromDoc(await db.doc('users/u3').get());
      expect(parsed.displayName, 'Legacy Name');
      expect(parsed.fullName, 'Legacy Name');
    });
  });

  group('device-control permission', () {
    test('active administrators may control devices without lab assignments', () {
      expect(user(role: UserRole.admin, assignedLabIds: const []).mayControlDevices, isTrue);
    });

    test('staff can control devices when assigned to a lab', () {
      expect(user(role: UserRole.staff, assignedLabIds: const ['lab-1']).mayControlDevices, isTrue);
      expect(user(role: UserRole.staff, assignedLabIds: const []).mayControlDevices, isFalse);
    });

    test('instructors can control devices when assigned to a lab', () {
      expect(user(role: UserRole.instructor, assignedLabIds: const ['lab-1']).mayControlDevices, isTrue);
      expect(user(role: UserRole.instructor, assignedLabIds: const []).mayControlDevices, isFalse);
    });

    test('pending and disabled accounts never control devices', () {
      expect(user(role: UserRole.admin, status: AccountStatus.pending, assignedLabIds: const ['lab-1']).mayControlDevices, isFalse);
      expect(user(role: UserRole.staff, status: AccountStatus.disabled, assignedLabIds: const ['lab-1']).mayControlDevices, isFalse);
      expect(user(role: UserRole.instructor, status: AccountStatus.pending, assignedLabIds: const ['lab-1']).mayControlDevices, isFalse);
    });

    test('lab access is scoped by assignment for staff/instructor', () {
      final staff = user(role: UserRole.staff, assignedLabIds: const ['lab-1']);
      expect(staff.canAccessLab('lab-1'), isTrue);
      expect(staff.canAccessLab('lab-2'), isFalse);
      expect(staff.canControlLab('lab-1'), isTrue);
      expect(staff.canControlLab('lab-2'), isFalse);
      final admin = user(role: UserRole.admin);
      expect(admin.canAccessLab('lab-2'), isTrue);
    });
  });
}
