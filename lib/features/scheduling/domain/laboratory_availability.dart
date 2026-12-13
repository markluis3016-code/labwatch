import '../../../shared/models/lab.dart';
import '../../../shared/models/reservation.dart';

enum LabAvailabilityStatus {
  vacant,
  pendingRequest,
  reserved,
  unavailable;

  String get label => switch (this) {
        LabAvailabilityStatus.vacant => 'Vacant',
        LabAvailabilityStatus.pendingRequest => 'Pending request',
        LabAvailabilityStatus.reserved => 'Reserved',
        LabAvailabilityStatus.unavailable => 'Unavailable',
      };

  bool get isBookable =>
      this == LabAvailabilityStatus.vacant ||
      this == LabAvailabilityStatus.pendingRequest;
}

class LabAvailability {
  const LabAvailability({
    required this.lab,
    required this.status,
    this.overlappingReservation,
  });

  final Lab lab;
  final LabAvailabilityStatus status;
  final Reservation? overlappingReservation;
}

/// Computes per-laboratory availability for a selected time slot.
///
/// Overlap rule: existingStart < selectedEnd AND existingEnd > selectedStart.
/// Back-to-back slots do not overlap. Cancelled/rejected reservations are ignored.
class LaboratoryAvailabilityService {
  const LaboratoryAvailabilityService();

  static bool overlaps({
    required DateTime existingStart,
    required DateTime existingEnd,
    required DateTime selectedStart,
    required DateTime selectedEnd,
  }) {
    return existingStart.isBefore(selectedEnd) && existingEnd.isAfter(selectedStart);
  }

  List<LabAvailability> evaluate({
    required List<Lab> labs,
    required List<Reservation> reservations,
    required DateTime selectedStart,
    required DateTime selectedEnd,
  }) {
    final relevant = reservations.where((r) {
      if (r.status == ReservationStatus.cancelled ||
          r.status == ReservationStatus.rejected ||
          r.status == ReservationStatus.completed) {
        return false;
      }
      // Only approved/pending block/affect availability.
      if (r.status != ReservationStatus.approved &&
          r.status != ReservationStatus.pending) {
        return false;
      }
      return overlaps(
        existingStart: r.startAt,
        existingEnd: r.endAt,
        selectedStart: selectedStart,
        selectedEnd: selectedEnd,
      );
    }).toList();

    final items = <LabAvailability>[];
    for (final lab in labs) {
      if (!lab.status.canBeReserved) {
        items.add(LabAvailability(lab: lab, status: LabAvailabilityStatus.unavailable));
        continue;
      }

      final overlapsForLab = relevant.where((r) => r.labId == lab.id).toList()
        ..sort((a, b) => a.startAt.compareTo(b.startAt));

      final approved = overlapsForLab.where((r) => r.status == ReservationStatus.approved).toList();
      if (approved.isNotEmpty) {
        items.add(LabAvailability(
          lab: lab,
          status: LabAvailabilityStatus.reserved,
          overlappingReservation: approved.first,
        ));
        continue;
      }

      final pending = overlapsForLab.where((r) => r.status == ReservationStatus.pending).toList();
      if (pending.isNotEmpty) {
        items.add(LabAvailability(
          lab: lab,
          status: LabAvailabilityStatus.pendingRequest,
          overlappingReservation: pending.first,
        ));
        continue;
      }

      items.add(LabAvailability(lab: lab, status: LabAvailabilityStatus.vacant));
    }

    items.sort((a, b) {
      int rank(LabAvailabilityStatus s) => switch (s) {
            LabAvailabilityStatus.vacant => 0,
            LabAvailabilityStatus.pendingRequest => 1,
            LabAvailabilityStatus.reserved => 2,
            LabAvailabilityStatus.unavailable => 3,
          };
      final r = rank(a.status).compareTo(rank(b.status));
      if (r != 0) return r;
      return a.lab.displayName.toLowerCase().compareTo(b.lab.displayName.toLowerCase());
    });
    return items;
  }
}
