import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../domain/device_control_labels.dart';

/// Local-only simulation for device control when no physical IoT gateway is
/// available.
///
/// IMPORTANT: This is demonstration/simulation state only.
/// - Do NOT write these values to Firestore telemetry or device command
///   collections.
/// - Do NOT treat simulated state as real gateway/device execution.
/// - Keep this separate from [DeviceControlRepository] so a real IoT gateway can
///   be integrated later by routing real commands through the repository and
///   reflecting confirmed gateway telemetry/status in the UI.
const _kSimStatesKey = 'labwatch_sim_device_states_v1';
const _kSimHistoryKey = 'labwatch_sim_device_history_v1';

/// Simulated IoT-controlled laboratory appliances.
enum SimDeviceKind { light, ac }

extension SimDeviceKindX on SimDeviceKind {
  String get label => switch (this) {
        SimDeviceKind.light => DeviceControlLabels.lights,
        SimDeviceKind.ac => DeviceControlLabels.airConditioner,
      };

  /// Keys used for persisted simulation state and alert source keys.
  String get storageKey => switch (this) {
        SimDeviceKind.light => 'light',
        SimDeviceKind.ac => 'ac',
      };

  static SimDeviceKind? tryParse(Object? value) {
    final name = value is String ? value.trim() : '';
    return switch (name) {
      'light' || 'lights' => SimDeviceKind.light,
      'ac' || 'air_conditioning' || 'airConditioning' => SimDeviceKind.ac,
      _ => null,
    };
  }

  static SimDeviceKind parse(Object? value) =>
      tryParse(value) ?? SimDeviceKind.light;
}

/// State of a single simulated appliance in a laboratory.
class SimApplianceState {
  const SimApplianceState({this.isOn = false, this.turnedOnAt});

  final bool isOn;

  /// When the appliance was last switched ON (local/simulated time).
  final DateTime? turnedOnAt;

  SimApplianceState copyWith({bool? isOn, DateTime? turnedOnAt}) =>
      SimApplianceState(
        isOn: isOn ?? this.isOn,
        turnedOnAt: turnedOnAt,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'isOn': isOn,
        if (turnedOnAt != null) 'turnedOnAt': turnedOnAt!.toIso8601String(),
      };

  factory SimApplianceState.fromJson(Object? value) {
    if (value is! Map) return const SimApplianceState();
    final map = Map<String, dynamic>.from(value);
    final isOn = map['isOn'] == true;
    DateTime? turnedOnAt;
    final raw = map['turnedOnAt'];
    if (raw is String && raw.isNotEmpty) {
      turnedOnAt = DateTime.tryParse(raw);
    }
    return SimApplianceState(isOn: isOn, turnedOnAt: isOn ? turnedOnAt : null);
  }
}

/// Simulated appliance states for one laboratory.
class LabSimDeviceState {
  const LabSimDeviceState({this.appliances = const <SimDeviceKind, SimApplianceState>{}});

  final Map<SimDeviceKind, SimApplianceState> appliances;

  SimApplianceState appliance(SimDeviceKind device) =>
      appliances[device] ?? const SimApplianceState();

  bool isOn(SimDeviceKind device) => appliance(device).isOn;

  DateTime? turnedOnAt(SimDeviceKind device) => appliance(device).turnedOnAt;

  /// Backwards-compatible accessors used by existing UI code.
  bool get lightOn => isOn(SimDeviceKind.light);
  bool get acOn => isOn(SimDeviceKind.ac);

  LabSimDeviceState copyWith({Map<SimDeviceKind, SimApplianceState>? appliances}) =>
      LabSimDeviceState(appliances: appliances ?? this.appliances);

  LabSimDeviceState withAppliance(SimDeviceKind device, SimApplianceState state) {
    final next = Map<SimDeviceKind, SimApplianceState>.from(appliances);
    next[device] = state;
    return LabSimDeviceState(appliances: next);
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'appliances': <String, dynamic>{
          for (final kind in simulatedAppliances)
            if (appliances[kind] != null)
              kind.storageKey: appliances[kind]!.toJson(),
        },
      };

  factory LabSimDeviceState.fromJson(Object? value) {
    if (value is! Map) return const LabSimDeviceState();
    final map = Map<String, dynamic>.from(value);

    // New format.
    final rawAppliances = map['appliances'];
    if (rawAppliances is Map) {
      final appliances = <SimDeviceKind, SimApplianceState>{};
      for (final entry in rawAppliances.entries) {
        final kind = SimDeviceKindX.tryParse(entry.key);
        if (kind == null) continue; // Drop appliances outside lighting/AC.
        appliances[kind] = SimApplianceState.fromJson(entry.value);
      }
      return LabSimDeviceState(appliances: appliances);
    }

    // Legacy format migration: {lightOn: bool, acOn: bool}
    final appliances = <SimDeviceKind, SimApplianceState>{};
    if (map.containsKey('lightOn')) {
      final on = map['lightOn'] == true;
      appliances[SimDeviceKind.light] = SimApplianceState(
        isOn: on,
        turnedOnAt: on ? DateTime.now() : null,
      );
    }
    if (map.containsKey('acOn')) {
      final on = map['acOn'] == true;
      appliances[SimDeviceKind.ac] = SimApplianceState(
        isOn: on,
        turnedOnAt: on ? DateTime.now() : null,
      );
    }
    return LabSimDeviceState(appliances: appliances);
  }
}

class SimulatedDeviceActivity {
  const SimulatedDeviceActivity({
    required this.id,
    required this.labId,
    required this.labName,
    required this.device,
    required this.turnedOn,
    required this.at,
    required this.actorUid,
    required this.actorName,
  });

  final String id;
  final String labId;
  final String labName;
  final SimDeviceKind device;
  final bool turnedOn;
  final DateTime at;
  final String actorUid;
  final String actorName;

  String get actionLabel => turnedOn ? 'turned ON' : 'turned OFF';

  Map<String, dynamic> toJson() => {
        'id': id,
        'labId': labId,
        'labName': labName,
        'device': device.name,
        'turnedOn': turnedOn,
        'at': at.toIso8601String(),
        'actorUid': actorUid,
        'actorName': actorName,
      };

  static SimulatedDeviceActivity? tryFromJson(Object? value) {
    final map = value is Map ? Map<String, dynamic>.from(value) : const {};
    final device = SimDeviceKindX.tryParse(map['device']);
    if (device == null) return null; // Drop records for removed appliances.
    DateTime at;
    try {
      at = DateTime.parse(map['at'] as String? ?? '');
    } catch (_) {
      at = DateTime.fromMillisecondsSinceEpoch(0);
    }
    return SimulatedDeviceActivity(
      id: (map['id'] as String?) ?? '',
      labId: (map['labId'] as String?) ?? '',
      labName: (map['labName'] as String?) ?? '',
      device: device,
      turnedOn: map['turnedOn'] == true,
      at: at,
      actorUid: (map['actorUid'] as String?) ?? '',
      actorName: (map['actorName'] as String?) ?? '',
    );
  }

  factory SimulatedDeviceActivity.fromJson(Object? value) {
    return tryFromJson(value) ??
        SimulatedDeviceActivity(
          id: '',
          labId: '',
          labName: '',
          device: SimDeviceKind.light,
          turnedOn: false,
          at: DateTime.fromMillisecondsSinceEpoch(0),
          actorUid: '',
          actorName: '',
        );
  }
}

class SimulationControlState {
  const SimulationControlState({
    this.statesByLab = const <String, LabSimDeviceState>{},
    this.history = const <SimulatedDeviceActivity>[],
    this.loaded = false,
  });

  final Map<String, LabSimDeviceState> statesByLab;
  final List<SimulatedDeviceActivity> history;
  final bool loaded;

  LabSimDeviceState stateFor(String labId) =>
      statesByLab[labId] ?? const LabSimDeviceState();

  List<SimulatedDeviceActivity> historyFor(String labId) => history
      .where((entry) => entry.labId == labId)
      .toList(growable: false);

  /// Total number of simulated IoT appliances currently ON across laboratories.
  int get totalAppliancesOn {
    var count = 0;
    for (final labState in statesByLab.values) {
      for (final kind in simulatedAppliances) {
        if (labState.isOn(kind)) count++;
      }
    }
    return count;
  }

  SimulationControlState copyWith({
    Map<String, LabSimDeviceState>? statesByLab,
    List<SimulatedDeviceActivity>? history,
    bool? loaded,
  }) =>
      SimulationControlState(
        statesByLab: statesByLab ?? this.statesByLab,
        history: history ?? this.history,
        loaded: loaded ?? this.loaded,
      );
}

class DeviceSimulationController
    extends StateNotifier<SimulationControlState> {
  DeviceSimulationController() : super(const SimulationControlState()) {
    _load();
  }

  SharedPreferences? _prefs;

  Future<void> _load() async {
    try {
      _prefs = await SharedPreferences.getInstance();
      final statesRaw = _prefs!.getString(_kSimStatesKey);
      final historyRaw = _prefs!.getString(_kSimHistoryKey);

      final states = <String, LabSimDeviceState>{};
      if (statesRaw != null && statesRaw.isNotEmpty) {
        final decoded = jsonDecode(statesRaw);
        if (decoded is Map) {
          for (final entry in decoded.entries) {
            states[entry.key.toString()] =
                LabSimDeviceState.fromJson(entry.value);
          }
        }
      }

      final history = <SimulatedDeviceActivity>[];
      if (historyRaw != null && historyRaw.isNotEmpty) {
        final decoded = jsonDecode(historyRaw);
        if (decoded is List) {
          for (final item in decoded) {
            final entry = SimulatedDeviceActivity.tryFromJson(item);
            if (entry != null) history.add(entry);
          }
        }
      }
      history.sort((a, b) => b.at.compareTo(a.at));

      state = SimulationControlState(
        statesByLab: states,
        history: history,
        loaded: true,
      );
    } catch (_) {
      state = state.copyWith(loaded: true);
    }
  }

  Future<void> _persist() async {
    try {
      _prefs ??= await SharedPreferences.getInstance();
      final statesMap = <String, dynamic>{
        for (final entry in state.statesByLab.entries)
          entry.key: entry.value.toJson(),
      };
      await _prefs!.setString(_kSimStatesKey, jsonEncode(statesMap));
      await _prefs!.setString(
        _kSimHistoryKey,
        jsonEncode(state.history.map((e) => e.toJson()).toList(growable: false)),
      );
    } catch (_) {
      // Keep in-memory simulation state even if local persistence fails.
    }
  }

  /// Applies a simulated control action locally (no Firestore/gateway writes).
  /// Returns false when the device is already in the requested state.
  Future<bool> setDevice({
    required String labId,
    required String labName,
    required SimDeviceKind device,
    required bool turnOn,
    required String actorUid,
    required String actorName,
  }) async {
    final current = state.stateFor(labId);
    if (current.isOn(device) == turnOn) return false;

    final now = DateTime.now();
    final updated = current.withAppliance(
      device,
      SimApplianceState(isOn: turnOn, turnedOnAt: turnOn ? now : null),
    );

    final entry = SimulatedDeviceActivity(
      id: '${now.microsecondsSinceEpoch}_${labId}_${device.name}',
      labId: labId,
      labName: labName,
      device: device,
      turnedOn: turnOn,
      at: now,
      actorUid: actorUid,
      actorName: actorName,
    );

    final nextStates = Map<String, LabSimDeviceState>.from(state.statesByLab)
      ..[labId] = updated;
    final nextHistory = <SimulatedDeviceActivity>[entry, ...state.history];
    // Keep history bounded locally.
    final bounded = nextHistory.length > 200
        ? nextHistory.sublist(0, 200)
        : nextHistory;

    state = state.copyWith(statesByLab: nextStates, history: bounded);
    await _persist();
    return true;
  }
}

/// IoT appliances managed in simulation mode (lighting and air conditioning only).
const simulatedAppliances = <SimDeviceKind>[
  SimDeviceKind.light,
  SimDeviceKind.ac,
];

final deviceSimulationProvider =
    StateNotifierProvider<DeviceSimulationController, SimulationControlState>(
  (ref) => DeviceSimulationController(),
);

/// Real IoT integration point (future): when a physical gateway is connected and
/// confirmed, prefer gateway-reported telemetry/status and real command
/// execution via [DeviceControlRepository]/backend over local simulation.
final isSimulationModeProvider = Provider<bool>((ref) => true);
