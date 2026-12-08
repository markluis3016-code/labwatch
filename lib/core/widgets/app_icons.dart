import 'package:flutter/material.dart';

/// Centralized semantic icon mapping for LabWatch.
///
/// Uses a consistent Material outlined icon family for a clean, professional
/// appearance. Filled/rounded icons are reserved for active navigation states
/// where stronger emphasis improves wayfinding.
abstract final class AppIcons {
  // ── Brand / app chrome ──────────────────────────────────────────────────
  static const IconData app = Icons.science_outlined;

  // ── Primary navigation ──────────────────────────────────────────────────
  static const IconData dashboard = Icons.space_dashboard_outlined;
  static const IconData dashboardActive = Icons.space_dashboard_rounded;

  static const IconData lab = Icons.science_outlined;
  static const IconData labActive = Icons.science_rounded;

  static const IconData alert = Icons.warning_amber_outlined;
  static const IconData alertActive = Icons.warning_amber_rounded;

  static const IconData schedule = Icons.calendar_month_outlined;
  static const IconData scheduleActive = Icons.calendar_month_rounded;

  static const IconData equipment = Icons.inventory_2_outlined;
  static const IconData equipmentActive = Icons.inventory_2_rounded;

  static const IconData inspection = Icons.fact_check_outlined;
  static const IconData inspectionActive = Icons.fact_check_rounded;

  static const IconData activity = Icons.history_outlined;
  static const IconData activityActive = Icons.history_rounded;

  static const IconData report = Icons.insert_chart_outlined_rounded;
  static const IconData reportActive = Icons.insert_chart_rounded;

  static const IconData userManagement = Icons.manage_accounts_outlined;
  static const IconData userManagementActive = Icons.manage_accounts_rounded;

  static const IconData settings = Icons.settings_outlined;
  static const IconData settingsActive = Icons.settings_rounded;

  static const IconData notification = Icons.notifications_outlined;
  static const IconData notificationActive = Icons.notifications_rounded;

  static const IconData control = Icons.tune_outlined;
  static const IconData controlActive = Icons.tune_rounded;

  static const IconData account = Icons.person_outline_rounded;
  static const IconData accountActive = Icons.person_rounded;

  // ── Status / conditions ──────────────────────────────────────────────────
  static const IconData statusAvailable = Icons.check_circle_outline_rounded;
  static const IconData statusReserved = Icons.event_available_outlined;
  static const IconData statusOccupied = Icons.sensors_outlined;
  static const IconData statusMaintenance = Icons.handyman_outlined;
  static const IconData statusOffline = Icons.sensors_off_outlined;
  static const IconData statusUnknown = Icons.help_outline_rounded;

  static const IconData conditionGood = Icons.verified_outlined;
  static const IconData conditionNeedsRepair = Icons.build_circle_outlined;
  static const IconData conditionDamaged = Icons.report_problem_outlined;
  static const IconData conditionMissing = Icons.remove_circle_outline;

  static const IconData reservationPending = Icons.hourglass_top_outlined;
  static const IconData reservationApproved = Icons.check_circle_outline_rounded;
  static const IconData reservationRejected = Icons.cancel_outlined;
  static const IconData reservationCancelled = Icons.block_outlined;
  static const IconData reservationCompleted = Icons.task_alt_outlined;

  static const IconData severityInfo = Icons.info_outline_rounded;
  static const IconData severityWarning = Icons.warning_amber_outlined;
  static const IconData severityCritical = Icons.error_outline_rounded;

  static const IconData categoryEnergy = Icons.bolt_outlined;
  static const IconData categoryLab = Icons.science_outlined;
  static const IconData categoryEquipment = Icons.inventory_2_outlined;
  static const IconData categoryReservation = Icons.event_available_outlined;
  static const IconData categoryAccount = Icons.manage_accounts_outlined;
  static const IconData categorySystem = Icons.settings_outlined;

  // ── Common actions ───────────────────────────────────────────────────────
  static const IconData add = Icons.add_rounded;
  static const IconData edit = Icons.edit_outlined;
  static const IconData save = Icons.save_outlined;
  static const IconData close = Icons.close_rounded;
  static const IconData search = Icons.search_rounded;
  static const IconData refresh = Icons.refresh_rounded;
  static const IconData back = Icons.arrow_back_rounded;
  static const IconData forward = Icons.arrow_forward_rounded;
  static const IconData chevronLeft = Icons.chevron_left_rounded;
  static const IconData chevronRight = Icons.chevron_right_rounded;
  static const IconData logout = Icons.logout_rounded;
  static const IconData login = Icons.login_rounded;
  static const IconData delete = Icons.delete_outline_rounded;
  static const IconData filter = Icons.filter_list_rounded;
  static const IconData more = Icons.more_horiz_rounded;
  static const IconData menu = Icons.menu_rounded;
  static const IconData open = Icons.open_in_new_rounded;

  // ── Entities / concepts ─────────────────────────────────────────────────
  static const IconData person = Icons.person_outline_rounded;
  static const IconData people = Icons.groups_outlined;
  static const IconData badge = Icons.badge_outlined;
  static const IconData email = Icons.mail_outline_rounded;
  static const IconData phone = Icons.phone_outlined;
  static const IconData lock = Icons.lock_outline_rounded;
  static const IconData visibility = Icons.visibility_outlined;
  static const IconData visibilityOff = Icons.visibility_off_outlined;
  static const IconData calendar = Icons.calendar_today_outlined;
  static const IconData time = Icons.schedule_outlined;
  static const IconData location = Icons.place_outlined;
  static const IconData building = Icons.apartment_outlined;
  static const IconData tag = Icons.sell_outlined;
  static const IconData notes = Icons.notes_outlined;
  static const IconData description = Icons.description_outlined;
  static const IconData history = Icons.history_outlined;
  static const IconData pdf = Icons.picture_as_pdf_outlined;
  static const IconData doneAll = Icons.done_all_rounded;
  static const IconData check = Icons.check_rounded;
  static const IconData cancel = Icons.cancel_outlined;
  static const IconData block = Icons.block_outlined;
  static const IconData verified = Icons.verified_user_outlined;
  static const IconData reportProblem = Icons.report_problem_outlined;
  static const IconData info = Icons.info_outline_rounded;
  static const IconData error = Icons.error_outline_rounded;
  static const IconData cloudOff = Icons.cloud_off_outlined;
  static const IconData wifiOff = Icons.wifi_off_rounded;
  static const IconData searchOff = Icons.search_off_rounded;
  static const IconData hourglass = Icons.hourglass_top_outlined;
  static const IconData hourglassEmpty = Icons.hourglass_empty_outlined;
  static const IconData power = Icons.power_settings_new_rounded;
  static const IconData lightbulb = Icons.lightbulb_outline_rounded;
  static const IconData ac = Icons.ac_unit_rounded;
  static const IconData sensors = Icons.sensors_outlined;
  static const IconData sensorsOff = Icons.sensors_off_outlined;
  static const IconData lightMode = Icons.light_mode_outlined;
  static const IconData darkMode = Icons.dark_mode_outlined;
  static const IconData markRead = Icons.done_all_rounded;
  static const IconData acknowledge = Icons.visibility_outlined;
  static const IconData resolve = Icons.task_alt_outlined;
  static const IconData eventBusy = Icons.event_busy_outlined;
  static const IconData eventAvailable = Icons.event_available_outlined;
  static const IconData noNotifications = Icons.notifications_off_outlined;
  static const IconData construction = Icons.construction_outlined;
  static const IconData sync = Icons.sync_rounded;
  static const IconData link = Icons.link_rounded;
  static const IconData toggleOn = Icons.toggle_on_outlined;
  static const IconData toggleOff = Icons.toggle_off_outlined;
  static const IconData commandHistory = Icons.receipt_long_outlined;
  static const IconData gatewayOnline = Icons.sensors_outlined;
  static const IconData gatewayOffline = Icons.sensors_off_outlined;
}