import 'package:flutter/material.dart';

import '../../shared/models/equipment.dart';
import '../../shared/models/lab.dart';
import '../../shared/models/lab_alert.dart';
import '../../shared/models/reservation.dart';
import '../widgets/app_icons.dart';
import 'app_theme.dart';

/// Central colour mapping so statuses look identical on every screen.
extension LabStatusColor on LabStatus {
  Color get color => switch (this) {
        LabStatus.available => AppColors.success,
        LabStatus.reserved => AppColors.warning,
        LabStatus.occupied => AppColors.critical,
        LabStatus.maintenance => AppColors.info,
        LabStatus.offline => AppColors.lightMuted,
        LabStatus.unknown => AppColors.lightMuted,
      };

  IconData get icon => switch (this) {
        LabStatus.available => AppIcons.statusAvailable,
        LabStatus.reserved => AppIcons.statusReserved,
        LabStatus.occupied => AppIcons.statusOccupied,
        LabStatus.maintenance => AppIcons.statusMaintenance,
        LabStatus.offline => AppIcons.statusOffline,
        LabStatus.unknown => AppIcons.statusUnknown,
      };
}

extension EquipmentConditionColor on EquipmentCondition {
  Color get color => switch (this) {
        EquipmentCondition.good => AppColors.success,
        EquipmentCondition.needsRepair => AppColors.warning,
        EquipmentCondition.damaged => AppColors.critical,
        EquipmentCondition.missing => AppColors.critical,
        EquipmentCondition.unknown => AppColors.lightMuted,
      };

  IconData get icon => switch (this) {
        EquipmentCondition.good => AppIcons.conditionGood,
        EquipmentCondition.needsRepair => AppIcons.conditionNeedsRepair,
        EquipmentCondition.damaged => AppIcons.conditionDamaged,
        EquipmentCondition.missing => AppIcons.conditionMissing,
        EquipmentCondition.unknown => AppIcons.statusUnknown,
      };
}

extension ReservationStatusColor on ReservationStatus {
  Color get color => switch (this) {
        ReservationStatus.pending => AppColors.warning,
        ReservationStatus.approved => AppColors.success,
        ReservationStatus.rejected => AppColors.critical,
        ReservationStatus.cancelled => AppColors.lightMuted,
        ReservationStatus.completed => AppColors.info,
      };

  IconData get icon => switch (this) {
        ReservationStatus.pending => AppIcons.reservationPending,
        ReservationStatus.approved => AppIcons.reservationApproved,
        ReservationStatus.rejected => AppIcons.reservationRejected,
        ReservationStatus.cancelled => AppIcons.reservationCancelled,
        ReservationStatus.completed => AppIcons.reservationCompleted,
      };
}

extension AlertSeverityColor on AlertSeverity {
  Color get color => switch (this) {
        AlertSeverity.info => AppColors.info,
        AlertSeverity.warning => AppColors.warning,
        AlertSeverity.critical => AppColors.critical,
      };

  IconData get icon => switch (this) {
        AlertSeverity.info => AppIcons.severityInfo,
        AlertSeverity.warning => AppIcons.severityWarning,
        AlertSeverity.critical => AppIcons.severityCritical,
      };
}

extension AlertCategoryIcon on AlertCategory {
  IconData get icon => switch (this) {
        AlertCategory.energy => AppIcons.categoryEnergy,
        AlertCategory.lab => AppIcons.categoryLab,
        AlertCategory.equipment => AppIcons.categoryEquipment,
        AlertCategory.reservation => AppIcons.categoryReservation,
        AlertCategory.account => AppIcons.categoryAccount,
        AlertCategory.system => AppIcons.categorySystem,
      };
}
