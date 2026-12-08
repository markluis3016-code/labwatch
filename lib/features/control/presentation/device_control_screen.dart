import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/ui_kit.dart';
import '../../../shared/models/lab.dart';
import '../../alerts/data/forgotten_appliance_watcher.dart';
import '../../authentication/data/auth_repository.dart';
import '../../labs/data/lab_repository.dart';
import '../data/device_control_repository.dart';
import '../data/device_simulation_repository.dart';
import '../../activity/data/activity_repository.dart';
import 'package:labwatch/core/widgets/app_icons.dart';

class DeviceControlScreen extends ConsumerStatefulWidget {
  const DeviceControlScreen({this.initialLabId, super.key});

  final String? initialLabId;

  @override
  ConsumerState<DeviceControlScreen> createState() =>
      _DeviceControlScreenState();
}

class _DeviceControlScreenState extends ConsumerState<DeviceControlScreen> {
  String? _labId;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _labId ??= widget.initialLabId;
  }

  @override
  Widget build(BuildContext context) {
    final user = ref.watch(currentUserProvider).valueOrNull;
    final labs = ref.watch(controllableLabsProvider);
    final selected = _resolveSelected(labs);

    return Scaffold(
      appBar: AppBar(title: const Text('Device control')),
      body: PageBody(
        child: ListView(
          children: [
            PageHeader(
              breadcrumb: user?.isAdmin == true ? 'Management' : 'Operations',
              title: user?.isAdmin == true
                  ? 'IoT device management & control'
                  : 'Laboratory device control',
              subtitle: user?.isAdmin == true
                  ? 'Monitor gateway connectivity and control laboratory lights and air conditioning across all laboratories.'
                  : 'Manage laboratory lights and air conditioning for your assigned laboratories. Gateway connectivity is shown per laboratory.',
            ),
            const SizedBox(height: 16),
            if (user == null || !user.mayControlDevices)
              const SectionCard(
                child: EmptyState(
                  icon: AppIcons.lock,
                  title: 'Not authorised',
                  message:
                      'Device control is available to Administrators, and to Staff/Instructor accounts assigned to at least one laboratory.',
                ),
              )
            else if (labs.isEmpty)
              const SectionCard(
                child: EmptyState(
                  icon: AppIcons.lab,
                  title: 'No controllable laboratories',
                  message:
                      'Ask an administrator to assign laboratories to your '
                      'account.',
                ),
              )
            else ...[
              SectionCard(
                child: DropdownButtonFormField<String>(
                  key: ValueKey(selected?.id),
                  initialValue: selected?.id,
                  decoration: const InputDecoration(
                    labelText: 'Laboratory',
                    prefixIcon: Icon(AppIcons.lab),
                  ),
                  items: [
                    for (final lab in labs)
                      DropdownMenuItem(
                        value: lab.id,
                        child: Text(lab.displayName),
                      ),
                  ],
                  onChanged: (value) => setState(() => _labId = value),
                ),
              ),
              const SizedBox(height: 14),
              if (selected != null) _LabSimulationControl(lab: selected),
            ],
          ],
        ),
      ),
    );
  }

  Lab? _resolveSelected(List<Lab> labs) {
    if (labs.isEmpty) return null;
    if (_labId != null) {
      for (final lab in labs) {
        if (lab.id == _labId) return lab;
      }
    }
    return labs.first;
  }
}

class _LabSimulationControl extends ConsumerStatefulWidget {
  const _LabSimulationControl({required this.lab});

  final Lab lab;

  @override
  ConsumerState<_LabSimulationControl> createState() =>
      _LabSimulationControlState();
}

class _LabSimulationControlState extends ConsumerState<_LabSimulationControl> {
  final Set<SimDeviceKind> _processing = <SimDeviceKind>{};

  Lab get lab => widget.lab;

  Future<void> _setDevice(
    BuildContext context, {
    required SimDeviceKind device,
    required bool turnOn,
  }) async {
    if (_processing.contains(device)) return;
    final user = ref.read(currentUserProvider).valueOrNull;
    if (user == null) return;

    // Backend/rules also enforce this: admin or assigned staff/instructor.
    final allowed = user.canControlLab(lab.id);
    if (!allowed) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content:
              const Text('You are not permitted to control this laboratory.'),
          backgroundColor: Theme.of(context).colorScheme.error,
        ),
      );
      return;
    }

    setState(() => _processing.add(device));
    try {
      // When a real gateway is connected, queue a command for IoT confirmation.
      if (lab.gatewayOnline) {
        await ref.read(deviceControlRepositoryProvider).queue(
              lab: lab,
              device: device == SimDeviceKind.light
                  ? CommandDevice.light
                  : CommandDevice.ac,
              turnOn: turnOn,
              actor: user,
            );
        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${device.label} ${turnOn ? 'ON' : 'OFF'} command sent. Waiting for device confirmation.',
            ),
          ),
        );
        return;
      }

      final previousState =
          ref.read(deviceSimulationProvider).stateFor(lab.id);
      final previousTurnedOnAt = previousState.turnedOnAt(device);

      // SIMULATION ONLY: updates local state/history and does not send real IoT
      // commands or write to Firestore telemetry/command collections.
      final changed =
          await ref.read(deviceSimulationProvider.notifier).setDevice(
                labId: lab.id,
                labName: lab.displayName,
                device: device,
                turnOn: turnOn,
                actorUid: user.uid,
                actorName:
                    user.displayName.isNotEmpty ? user.displayName : user.email,
              );

      if (!changed) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                '${device.label} is already ${turnOn ? 'ON' : 'OFF'}.',
              ),
            ),
          );
        }
        return;
      }

      // If a simulated appliance is switched OFF, resolve its forgotten-appliance
      // warning incident (if any) so notification status becomes Resolved.
      if (!turnOn && previousTurnedOnAt != null) {
        await ref.read(forgottenApplianceWatcherProvider).resolveForAppliance(
              labId: lab.id,
              appliance: device,
              turnedOnAt: previousTurnedOnAt,
              actorId: user.uid,
              labName: lab.displayName,
            );
      }

      await ref.read(activityRepositoryProvider).log(
            'command_queued',
            labId: lab.id,
            userName: user.displayName.isNotEmpty ? user.displayName : user.email,
            userRole: user.role.name,
            resource: device == SimDeviceKind.light ? 'lights' : 'aircon',
            result: 'simulated',
            details: '${device.label} turned ${turnOn ? 'ON' : 'OFF'} for ${lab.displayName} (simulation)',
          );

      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '[Simulation] ${device.label} turned ${turnOn ? 'ON' : 'OFF'}.',
          ),
        ),
      );
    } catch (e) {
      await ref.read(activityRepositoryProvider).log(
            'command_failed',
            labId: lab.id,
            userName: user.displayName.isNotEmpty ? user.displayName : user.email,
            userRole: user.role.name,
            resource: device == SimDeviceKind.light ? 'lights' : 'aircon',
            result: 'failed',
            details: 'Failed to turn ${turnOn ? 'ON' : 'OFF'} ${device.label} for ${lab.displayName}: $e',
          );
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Could not update ${device.label.toLowerCase()}. ${e.toString().contains('AppFailure') ? e.toString().replaceFirst('AppFailure: ', '') : 'Please try again.'}',
          ),
          backgroundColor: Theme.of(context).colorScheme.error,
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _processing.remove(device));
      } else {
        _processing.remove(device);
      }
    }
  }

  static IconData _iconFor(SimDeviceKind device) => switch (device) {
        SimDeviceKind.light => AppIcons.lightbulb,
        SimDeviceKind.ac => AppIcons.ac,
      };

  DateTime? _lastUpdateFor(
    List<SimulatedDeviceActivity> history,
    SimDeviceKind device,
  ) {
    for (final entry in history) {
      if (entry.device == device) return entry.at;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final sim = ref.watch(deviceSimulationProvider);
    final state = sim.stateFor(lab.id);
    final history = sim.historyFor(lab.id);
    // Real gateway command history remains separate (no simulated records here).
    final realCommands = ref.watch(labCommandsProvider(lab.id)).valueOrNull ??
        const <DeviceCommand>[];
    final scheme = Theme.of(context).colorScheme;

    final labMeta = [
      if (lab.where.isNotEmpty) lab.where,
      if (lab.number.trim().isNotEmpty) 'Lab ${lab.number.trim()}',
    ].join(' · ');

    final applianceCards = [
      for (final device in simulatedAppliances)
        _SimDeviceCard(
          title: device.label,
          icon: _iconFor(device),
          isOn: state.isOn(device),
          turnedOnAt: state.turnedOnAt(device),
          lastUpdatedAt: _lastUpdateFor(history, device),
          processing: _processing.contains(device),
          onTurnOn: () => _setDevice(
            context,
            device: device,
            turnOn: true,
          ),
          onTurnOff: () => _setDevice(
            context,
            device: device,
            turnOn: false,
          ),
        ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SectionCard(
          title: lab.displayName,
          subtitle: labMeta.isEmpty
              ? 'IoT lighting and air conditioning (simulation)'
              : '$labMeta · IoT lighting and air conditioning (simulation)',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              InfoBanner(
                text: lab.gatewayOnline
                    ? 'Gateway connected. ON/OFF commands are sent to the IoT service and the interface updates after device confirmation. All actions are recorded in activity logs.'
                    : 'SIMULATION MODE: No IoT gateway is connected. Lighting and air conditioning states are simulated locally for development/testing. No physical device is controlled.',
                icon: AppIcons.info,
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  StatusPill(
                    label:
                        lab.gatewayOnline ? 'Gateway: Online' : 'Gateway: Offline',
                    color: lab.gatewayOnline
                        ? AppColors.success
                        : AppColors.lightMuted,
                    icon: lab.gatewayOnline
                        ? AppIcons.gatewayOnline
                        : AppIcons.gatewayOffline,
                  ),
                  StatusPill(
                    label: lab.gatewayOnline ? 'Control mode: IoT gateway' : 'Device status: Simulated',
                    color: lab.gatewayOnline ? AppColors.success : AppColors.info,
                    icon: AppIcons.info,
                  ),
                ],
              ),
              const SizedBox(height: 14),
              LayoutBuilder(
                builder: (context, constraints) {
                  final wide = constraints.maxWidth >= 520;
                  if (!wide) {
                    return Column(
                      children: [
                        for (var i = 0; i < applianceCards.length; i++) ...[
                          applianceCards[i],
                          if (i != applianceCards.length - 1)
                            const SizedBox(height: 12),
                        ],
                      ],
                    );
                  }
                  final left = <Widget>[];
                  final right = <Widget>[];
                  for (var i = 0; i < applianceCards.length; i++) {
                    (i.isEven ? left : right).add(applianceCards[i]);
                  }
                  Widget column(List<Widget> items) => Column(
                        children: [
                          for (var i = 0; i < items.length; i++) ...[
                            items[i],
                            if (i != items.length - 1)
                              const SizedBox(height: 12),
                          ],
                        ],
                      );
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: column(left)),
                      const SizedBox(width: 12),
                      Expanded(child: column(right)),
                    ],
                  );
                },
              ),
              if (!sim.loaded)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(
                    'Loading saved simulated appliance state…',
                    style: Theme.of(context)
                        .textTheme
                        .bodySmall
                        ?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        SectionCard(
          title: 'Recent device activity',
          subtitle: 'Simulated actions performed from this device control panel.',
          child: history.isEmpty
              ? const EmptyState(
                  icon: AppIcons.commandHistory,
                  title: 'No activity yet',
                  message:
                      'Turn the simulated lights or air conditioning on/off to '
                      'record an action for this laboratory.',
                )
              : Column(
                  children: [
                    for (final entry in history.take(30))
                      _SimActivityTile(entry: entry),
                  ],
                ),
        ),
        const SizedBox(height: 14),
        SectionCard(
          title: 'Gateway command history',
          subtitle:
              'Queued and executed commands reported by a connected gateway.',
          trailing: TextButton.icon(
            onPressed: () => context.go('/activity'),
            icon: const Icon(AppIcons.history, size: 18),
            label: const Text('Activity'),
          ),
          child: realCommands.isEmpty
              ? const EmptyState(
                  icon: AppIcons.cloudOff,
                  title: 'No gateway commands',
                  message:
                      'Gateway commands appear here when a connected gateway '
                      'reports execution status. Simulated controls do not create '
                      'gateway commands.',
                )
              : Column(
                  children: [
                    for (final command in realCommands.take(20))
                      _RealCommandTile(command: command),
                  ],
                ),
        ),
      ],
    );
  }
}

class _SimDeviceCard extends StatelessWidget {
  const _SimDeviceCard({
    required this.title,
    required this.icon,
    required this.isOn,
    required this.onTurnOn,
    required this.onTurnOff,
    this.turnedOnAt,
    this.lastUpdatedAt,
    this.processing = false,
  });

  final String title;
  final IconData icon;
  final bool isOn;
  final DateTime? turnedOnAt;
  final DateTime? lastUpdatedAt;
  final bool processing;
  final VoidCallback onTurnOn;
  final VoidCallback onTurnOff;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    final duration = reduceMotion
        ? Duration.zero
        : const Duration(milliseconds: 220);
    final scheme = Theme.of(context).colorScheme;
    final statusLabel = isOn ? 'ON' : 'OFF';
    final statusColor = isOn ? AppColors.success : scheme.onSurfaceVariant;
    final statusIcon = isOn ? AppIcons.statusAvailable : AppIcons.statusOffline;

    final turnOnBusy = processing && !isOn;
    final turnOffBusy = processing && isOn;

    Widget actionLabel({
      required bool busy,
      required String label,
      required IconData icon,
    }) {
      if (!busy) return Text(label);
      return Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: 8),
          Text(label),
        ],
      );
    }

    final lastUpdateText = lastUpdatedAt == null
        ? 'Last update: No updates yet'
        : 'Last update: ${DateFormat.yMMMd().add_jm().format(lastUpdatedAt!)}';

    return AnimatedContainer(
      duration: duration,
      curve: Curves.easeOutCubic,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isOn
              ? statusColor.withValues(alpha: 0.45)
              : scheme.outlineVariant,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: scheme.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                ),
              ),
              AnimatedSwitcher(
                duration: duration,
                child: StatusPill(
                  key: ValueKey('${title}_$statusLabel'),
                  label: statusLabel,
                  color: statusColor,
                  dense: true,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          AnimatedSwitcher(
            duration: duration,
            child: Row(
              key: ValueKey('${title}_status_$statusLabel'),
              children: [
                Icon(statusIcon, color: statusColor, size: 18),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Status: $statusLabel (simulated)',
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: statusColor,
                        ),
                  ),
                ),
              ],
            ),
          ),
          if (isOn && turnedOnAt != null) ...[
            const SizedBox(height: 6),
            Text(
              'Turned on: ${DateFormat.yMMMd().add_jm().format(turnedOnAt!)}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
          const SizedBox(height: 4),
          Text(
            lastUpdateText,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: FilledButton.icon(
                  onPressed: (isOn || processing) ? null : onTurnOn,
                  icon: turnOnBusy
                      ? const SizedBox.shrink()
                      : const Icon(AppIcons.power, size: 18),
                  label: actionLabel(
                    busy: turnOnBusy,
                    label: 'Turn on',
                    icon: AppIcons.power,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: (!isOn || processing) ? null : onTurnOff,
                  icon: turnOffBusy
                      ? const SizedBox.shrink()
                      : const Icon(AppIcons.statusOffline, size: 18),
                  label: actionLabel(
                    busy: turnOffBusy,
                    label: 'Turn off',
                    icon: AppIcons.statusOffline,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SimActivityTile extends StatelessWidget {
  const _SimActivityTile({required this.entry});

  final SimulatedDeviceActivity entry;

  @override
  Widget build(BuildContext context) {
    final on = entry.turnedOn;
    final color = on ? AppColors.success : AppColors.lightMuted;
    final who = entry.actorName.isNotEmpty ? entry.actorName : 'A user';
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        on ? AppIcons.toggleOn : AppIcons.toggleOff,
        color: color,
      ),
      title: Text(
        '$who ${entry.actionLabel} ${entry.labName} ${entry.device.label}',
      ),
      subtitle: Text(DateFormat.yMMMd().add_jm().format(entry.at)),
      trailing: StatusPill(
        label: on ? 'ON' : 'OFF',
        color: color,
        dense: true,
      ),
    );
  }
}

class _RealCommandTile extends StatelessWidget {
  const _RealCommandTile({required this.command});

  final DeviceCommand command;

  @override
  Widget build(BuildContext context) {
    final (color, icon) = switch (command.state) {
      CommandState.pending => (AppColors.warning, AppIcons.reservationPending),
      CommandState.processing => (AppColors.info, AppIcons.sync),
      CommandState.succeeded => (AppColors.success, AppIcons.statusAvailable),
      CommandState.failed => (AppColors.critical, AppIcons.error),
      CommandState.offline => (AppColors.lightMuted, AppIcons.statusOffline),
    };
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon, color: color),
      title: Text(
        '${command.device == CommandDevice.light ? 'Lights' : 'Air conditioning'} '
        '${command.action.toUpperCase()}',
      ),
      subtitle: Text(
        [
          if (command.createdAt != null)
            DateFormat.yMMMd().add_jm().format(command.createdAt!),
          if (command.error != null && command.error!.isNotEmpty) command.error!,
        ].join(' · '),
      ),
      trailing: StatusPill(
        label: command.state.label,
        color: color,
        dense: true,
      ),
    );
  }
}
