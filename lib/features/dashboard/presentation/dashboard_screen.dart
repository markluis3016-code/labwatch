import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/status_colors.dart';
import '../../../core/widgets/account_chips.dart';
import '../../../core/widgets/ui_kit.dart';
import '../../../shared/models/app_user.dart';
import '../../../shared/models/lab.dart';
import '../../../shared/models/lab_alert.dart';
import '../../activity/data/activity_providers.dart';
import '../../alerts/data/alert_repository.dart';
import '../../authentication/data/auth_repository.dart';
import '../../labs/data/lab_repository.dart';
import '../../monitoring/data/telemetry_providers.dart';
import '../../monitoring/domain/telemetry.dart';
import '../../scheduling/data/reservation_repository.dart';
import '../../../shared/models/reservation.dart';

class DashboardScreen extends ConsumerWidget {
  const DashboardScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final userAsync = ref.watch(currentUserProvider);
    final user = userAsync.valueOrNull;
    final shellHandlesChrome = Scaffold.maybeOf(context)?.hasDrawer ?? false;
    return Scaffold(
      body: PageBody(
        child: ListView(
          children: [
            if (!shellHandlesChrome)
              const PageHeader(
                breadcrumb: 'Overview',
                title: 'Dashboard',
                subtitle:
                    'IoT laboratory monitoring and appliance control overview.',
              )
            else
              Text(
                'IoT laboratory monitoring and appliance control overview.',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
              ),
            const SizedBox(height: 16),
            if (userAsync.isLoading)
              const SectionCard(
                child: LoadingState(label: 'Loading your account...'),
              )
            else ...[
              if (user != null) ...[
                _Welcome(user: user),
                const SizedBox(height: 16),
              ],
              if (user?.isAdmin == true)
                _AdminDashboard(user: user!)
              else if (user?.isStaff == true)
                _StaffDashboard(user: user!)
              else if (user?.isInstructor == true)
                _InstructorDashboard(user: user!)
              else
                const SectionCard(
                  child: EmptyState(
                    icon: Icons.lock_outline,
                    title: 'Account not ready',
                    message: 'Your account role is not configured.',
                  ),
                ),
            ],
            const SizedBox(height: 16),
            const _DemoModeCard(),
          ],
        ),
      ),
    );
  }
}

class _Welcome extends StatelessWidget {
  const _Welcome({required this.user});
  final AppUser user;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final name = user.displayName.isEmpty ? user.email : user.displayName;
    return SectionCard(
      child: Row(
        children: [
          CircleAvatar(radius: 26, child: Text(user.initials, style: const TextStyle(fontWeight: FontWeight.w700))),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Welcome, $name', style: theme.textTheme.titleLarge),
                const SizedBox(height: 2),
                Text('${user.role.label} • ${DateFormat.yMMMMEEEEd().format(DateTime.now())}', style: theme.textTheme.bodySmall),
                const SizedBox(height: 8),
                Wrap(spacing: 8, runSpacing: 8, children: [RoleChip(user.role), AccountStatusChip(user.status)]),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _AdminDashboard extends ConsumerWidget {
  const _AdminDashboard({required this.user});
  final AppUser user;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final labs = ref.watch(labsProvider).valueOrNull ?? const <Lab>[];
    final alerts = ref.watch(alertsProvider).valueOrNull ?? const <LabAlert>[];
    final activity = ref.watch(activityFeedProvider).valueOrNull ?? const [];
    final labsById = ref.watch(labsByIdProvider);

    final occupied = labs.where((l) => l.status == LabStatus.occupied).length;
    final unoccupied = labs.where((l) => l.status != LabStatus.occupied).length;
    final connected = labs.where((l) => l.gatewayOnline).length;
    final disconnected = labs.length - connected;
    final activeAlerts = alerts.where((a) => !a.status.isResolved).toList();
    final telemetrySummary = _TelemetrySummary.fromLabs(ref, labs);
    final pendingReservations = ref.watch(pendingReservationsProvider).length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        StatGrid(maxColumns: 4, children: [
          StatTile(label: 'Total laboratories', value: '${labs.length}', icon: Icons.science_outlined, color: AppColors.royal, onTap: () => context.go('/labs')),
          StatTile(label: 'Occupied labs', value: '$occupied', icon: Icons.people_alt_outlined, color: AppColors.critical),
          StatTile(label: 'Unoccupied labs', value: '$unoccupied', icon: Icons.meeting_room_outlined, color: AppColors.success),
          StatTile(label: 'Pending reservations', value: '$pendingReservations', icon: Icons.event_note_outlined, color: pendingReservations == 0 ? AppColors.success : AppColors.warning, onTap: () => context.go('/schedule')),
          StatTile(label: 'Connected IoT devices', value: '$connected', icon: Icons.sensors, color: AppColors.success),
          StatTile(label: 'Disconnected IoT devices', value: '$disconnected', icon: Icons.sensors_off, color: disconnected == 0 ? AppColors.success : AppColors.warning),
          StatTile(label: 'Active alerts', value: '${activeAlerts.length}', icon: Icons.warning_amber_rounded, color: activeAlerts.isEmpty ? AppColors.success : AppColors.critical, onTap: () => context.go('/alerts')),
          StatTile(label: 'Lights/Aircon ON', value: '${telemetrySummary.lightsOn + telemetrySummary.acOn}', icon: Icons.power_settings_new, color: AppColors.info),
        ]),
        const SizedBox(height: 14),
        const _QuickActions(items: [
          _Action(Icons.science_outlined, 'Laboratory management', '/labs'),
          _Action(Icons.event_note_outlined, 'Reservation management', '/schedule'),
          _Action(Icons.manage_accounts_outlined, 'User management', '/admin/users'),
          _Action(Icons.devices_other_outlined, 'IoT device management', '/control'),
          _Action(Icons.warning_amber_rounded, 'Alerts', '/alerts'),
          _Action(Icons.history_rounded, 'Activity logs', '/activity'),
        ]),
        const SizedBox(height: 14),
        _LabStatusOverview(labs: labs),
        const SizedBox(height: 14),
        _RecentAlerts(alerts: activeAlerts, labsById: labsById),
        const SizedBox(height: 14),
        SectionCard(
          title: 'Recent system activities',
          subtitle: activity.isEmpty ? 'No activity recorded yet.' : '${activity.length} recent entries visible.',
          trailing: TextButton(onPressed: () => context.go('/activity'), child: const Text('Open logs')),
          child: const Text('Important administrative and appliance actions are recorded in Activity Logs.'),
        ),
      ],
    );
  }
}

class _StaffDashboard extends ConsumerWidget {
  const _StaffDashboard({required this.user});
  final AppUser user;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final labs = ref.watch(visibleLabsProvider);
    final alerts = ref.watch(alertsProvider).valueOrNull ?? const <LabAlert>[];
    final labsById = ref.watch(labsByIdProvider);
    final assignedIds = user.assignedLabIds.toSet();
    final myAlerts = alerts.where((a) => !a.status.isResolved && (a.labId.isEmpty || assignedIds.contains(a.labId))).toList();
    final telemetrySummary = _TelemetrySummary.fromLabs(ref, labs);
    final approvedReservations = ref.watch(staffApprovedReservationsProvider);

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      StatGrid(maxColumns: 4, children: [
        StatTile(label: 'Assigned laboratories', value: '${labs.length}', icon: Icons.science_outlined, color: AppColors.royal, onTap: () => context.go('/labs')),
        StatTile(label: 'Approved reservations', value: '${approvedReservations.length}', icon: Icons.event_available_outlined, color: AppColors.success, onTap: () => context.go('/schedule')),
        StatTile(label: 'Occupied labs', value: '${labs.where((l) => l.status == LabStatus.occupied).length}', icon: Icons.people_alt_outlined, color: AppColors.critical),
        StatTile(label: 'Active appliance alerts', value: '${myAlerts.length}', icon: Icons.warning_amber_rounded, color: myAlerts.isEmpty ? AppColors.success : AppColors.critical, onTap: () => context.go('/alerts')),
      ]),
      const SizedBox(height: 14),
      SectionCard(
        title: 'Assigned laboratory status',
        subtitle: 'IoT monitoring for laboratories assigned to you.',
        child: labs.isEmpty
            ? const EmptyState(icon: Icons.science_outlined, title: 'No laboratories assigned', message: 'Ask an administrator to assign laboratories to your account.')
            : Column(children: [for (final lab in labs) _LabMonitorTile(lab: lab)]),
      ),
      const SizedBox(height: 14),
      _TelemetryTotalsCard(summary: telemetrySummary),
      const SizedBox(height: 14),
      _RecentAlerts(alerts: myAlerts, labsById: labsById, title: 'Active alerts'),
    ]);
  }
}

class _InstructorDashboard extends ConsumerWidget {
  const _InstructorDashboard({required this.user});
  final AppUser user;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final labs = ref.watch(visibleLabsProvider);
    final alerts = ref.watch(alertsProvider).valueOrNull ?? const <LabAlert>[];
    final labsById = ref.watch(labsByIdProvider);
    final assignedIds = user.assignedLabIds.toSet();
    final myAlerts = alerts.where((a) => !a.status.isResolved && (a.labId.isEmpty || assignedIds.contains(a.labId))).toList();
    final telemetrySummary = _TelemetrySummary.fromLabs(ref, labs);
    final myReservations = ref.watch(myReservationsProvider).valueOrNull ?? const <Reservation>[];
    final pending = myReservations.where((r) => r.status == ReservationStatus.pending).length;
    final approved = myReservations.where((r) => r.status == ReservationStatus.approved).length;

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      StatGrid(maxColumns: 4, children: [
        StatTile(label: 'Assigned laboratories', value: '${labs.length}', icon: Icons.science_outlined, color: AppColors.royal, onTap: () => context.go('/labs')),
        StatTile(label: 'Pending requests', value: '$pending', icon: Icons.hourglass_top_rounded, color: pending == 0 ? AppColors.success : AppColors.warning, onTap: () => context.go('/schedule')),
        StatTile(label: 'Approved reservations', value: '$approved', icon: Icons.event_available_outlined, color: AppColors.success, onTap: () => context.go('/schedule')),
        StatTile(label: 'Active alerts', value: '${myAlerts.length}', icon: Icons.warning_amber_rounded, color: myAlerts.isEmpty ? AppColors.success : AppColors.critical, onTap: () => context.go('/alerts')),
      ]),
      const SizedBox(height: 14),
      SectionCard(
        title: 'Assigned laboratories',
        subtitle: 'Monitor occupancy, appliance status, and IoT connectivity.',
        child: labs.isEmpty
            ? const EmptyState(icon: Icons.science_outlined, title: 'No laboratories assigned', message: 'Ask an administrator to assign laboratories to your account.')
            : Column(children: [for (final lab in labs) _LabMonitorTile(lab: lab, showControls: true)]),
      ),
      const SizedBox(height: 14),
      _TelemetryTotalsCard(summary: telemetrySummary),
      const SizedBox(height: 14),
      _RecentAlerts(alerts: myAlerts, labsById: labsById, title: 'Important appliance alerts'),
    ]);
  }
}

class _LabMonitorTile extends ConsumerWidget {
  const _LabMonitorTile({required this.lab, this.showControls = true});
  final Lab lab;
  final bool showControls;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final reading = ref.watch(labTelemetryProvider(lab.id)).valueOrNull ?? LabTelemetry.offline(lab.id);
    String power(PowerState s) => switch (s) { PowerState.on => 'ON', PowerState.off => 'OFF', PowerState.unknown => 'Unknown' };
    final occupancy = reading.occupied == null ? (lab.status == LabStatus.occupied ? 'Occupied' : 'Unoccupied/Unknown') : (reading.occupied! ? 'Occupied' : 'Unoccupied');

    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(lab.status.icon, color: lab.status.color),
      title: Text(lab.displayName),
      subtitle: Text('Occupancy: $occupancy • Lights: ${power(reading.light)} • Aircon: ${power(reading.ac)} • ${lab.gatewayOnline ? 'Gateway online' : 'Gateway offline'}'),
      trailing: showControls ? TextButton(onPressed: () => context.go('/labs/${lab.id}'), child: const Text('Open')) : null,
      onTap: () => context.go('/labs/${lab.id}'),
    );
  }
}

class _TelemetryTotalsCard extends StatelessWidget {
  const _TelemetryTotalsCard({required this.summary});
  final _TelemetrySummary summary;
  @override
  Widget build(BuildContext context) {
    return SectionCard(
      title: 'IoT connectivity & appliance status',
      child: Wrap(spacing: 12, runSpacing: 8, children: [
        _pill(context, 'Gateways online', '${summary.gatewaysOnline}', AppColors.success),
        _pill(context, 'Gateways offline', '${summary.gatewaysOffline}', summary.gatewaysOffline == 0 ? AppColors.success : AppColors.warning),
        _pill(context, 'Lights ON', '${summary.lightsOn}', AppColors.warning),
        _pill(context, 'Aircon ON', '${summary.acOn}', AppColors.info),
        _pill(context, 'Unknown readings', '${summary.unknown}', Theme.of(context).colorScheme.onSurfaceVariant),
      ]),
    );
  }

  Widget _pill(BuildContext context, String label, String value, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(color: color.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(10), border: Border.all(color: color.withValues(alpha: 0.25))),
      child: Text('$label: $value', style: Theme.of(context).textTheme.bodySmall?.copyWith(color: color, fontWeight: FontWeight.w700)),
    );
  }
}

class _TelemetrySummary {
  const _TelemetrySummary({required this.lightsOn, required this.acOn, required this.gatewaysOnline, required this.gatewaysOffline, required this.unknown});
  final int lightsOn;
  final int acOn;
  final int gatewaysOnline;
  final int gatewaysOffline;
  final int unknown;

  static _TelemetrySummary fromLabs(WidgetRef ref, List<Lab> labs) {
    var lightsOn = 0;
    var acOn = 0;
    var unknown = 0;
    for (final lab in labs) {
      final t = ref.watch(labTelemetryProvider(lab.id)).valueOrNull ?? LabTelemetry.offline(lab.id);
      if (t.light == PowerState.on) lightsOn++;
      if (t.ac == PowerState.on) acOn++;
      if (t.light == PowerState.unknown || t.ac == PowerState.unknown || t.occupied == null) unknown++;
    }
    final gatewaysOnline = labs.where((l) => l.gatewayOnline).length;
    return _TelemetrySummary(lightsOn: lightsOn, acOn: acOn, gatewaysOnline: gatewaysOnline, gatewaysOffline: labs.length - gatewaysOnline, unknown: unknown);
  }
}

class _QuickActions extends StatelessWidget {
  const _QuickActions({required this.items});
  final List<_Action> items;
  @override
  Widget build(BuildContext context) {
    return SectionCard(title: 'Quick actions', child: Wrap(spacing: 8, runSpacing: 8, children: [
      for (final item in items) OutlinedButton.icon(onPressed: () => context.go(item.route), icon: Icon(item.icon, size: 18), label: Text(item.label)),
    ]));
  }
}

class _Action {
  const _Action(this.icon, this.label, this.route);
  final IconData icon;
  final String label;
  final String route;
}

class _RecentAlerts extends StatelessWidget {
  const _RecentAlerts({required this.alerts, required this.labsById, this.title = 'Active alerts'});
  final List<LabAlert> alerts;
  final Map<String, Lab> labsById;
  final String title;

  @override
  Widget build(BuildContext context) {
    final open = [...alerts]..sort((a, b) => (b.createdAt ?? DateTime(0)).compareTo(a.createdAt ?? DateTime(0)));
    return SectionCard(
      title: title,
      trailing: TextButton(onPressed: () => context.go('/alerts'), child: const Text('View all')),
      child: open.isEmpty
          ? const EmptyState(icon: Icons.check_circle_outline, title: 'No active alerts', message: 'Everything looks clear right now.')
          : Column(children: [
              for (final alert in open.take(5))
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(alert.category.icon, color: alert.severity.color),
                  title: Text(alert.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text([if (alert.labId.isNotEmpty) labsById[alert.labId]?.displayName ?? alert.labId, if (alert.createdAt != null) DateFormat.MMMd().add_jm().format(alert.createdAt!)].join(' • ')),
                  trailing: StatusPill(label: alert.severity.label, color: alert.severity.color, dense: true),
                  onTap: () => context.go('/alerts'),
                ),
            ]),
    );
  }
}

class _LabStatusOverview extends StatelessWidget {
  const _LabStatusOverview({required this.labs});
  final List<Lab> labs;
  @override
  Widget build(BuildContext context) {
    return SectionCard(
      title: 'Laboratory status overview',
      trailing: TextButton(onPressed: () => context.go('/labs'), child: const Text('Open labs')),
      child: labs.isEmpty
          ? const EmptyState(icon: Icons.science_outlined, title: 'No laboratories recorded')
          : Column(children: [
              for (final lab in labs.take(8))
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(lab.status.icon, color: lab.status.color),
                  title: Text(lab.displayName),
                  subtitle: Text([if (lab.building.isNotEmpty) lab.building, lab.gatewayOnline ? 'Gateway online' : 'Gateway offline'].join(' • ')),
                  trailing: StatusPill(label: lab.status.label, color: lab.status.color, dense: true),
                  onTap: () => context.go('/labs/${lab.id}'),
                ),
            ]),
    );
  }
}

class _DemoModeCard extends ConsumerWidget {
  const _DemoModeCard();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final demo = ref.watch(demoModeProvider);
    return SectionCard(
      title: 'Simulation / demo mode',
      subtitle: demo ? 'Demonstration mode is ON — values are SAMPLE DATA' : 'Demonstration mode is OFF — values come from sensors or show OFFLINE',
      child: SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Demonstration mode'),
        subtitle: const Text('Use sample telemetry for demos. Sample data never creates real energy alerts.'),
        value: demo,
        onChanged: (value) => ref.read(demoModeProvider.notifier).state = value,
      ),
    );
  }
}
