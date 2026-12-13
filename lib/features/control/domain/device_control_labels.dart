/// User-facing labels for the Device Control / simulation feature.
/// Keep display wording here (not DB field/enum names).
class DeviceControlLabels {
  const DeviceControlLabels._();

  static const lights = 'Lights';
  static const airConditioner = 'Air conditioner';

  static const simulationModeBanner =
      'SIMULATION MODE: No IoT gateway is connected. Lighting and air conditioner states are simulated locally for development/testing. No physical device is controlled.';

  static const labDescription = 'IoT lighting and air conditioner (simulation)';
  static String labDescriptionWithMeta(String labMeta) =>
      '$labMeta ? IoT lighting and air conditioner (simulation)';

  static const recentActivitySubtitle =
      'Simulated actions performed from this device control panel.';
  static const emptyActivityMessage =
      'Turn the simulated lights or air conditioner off to record an action for this laboratory.';

  /// Grace period after reservation end before auto-turn-off.
  static const autoShutoffGrace = Duration(minutes: 10);

  /// How often the in-app auto-shutoff checker runs (client-side fallback).
  static const autoShutoffCheckInterval = Duration(minutes: 5);

  static const autoOffReason = '(reservation ended)';
  static const autoActorName = 'System';

  static String autoTurnedOffMessage({
    required String labName,
    required String deviceLabel,
  }) =>
      '$labName $deviceLabel was automatically turned off because the reservation ended.';
}

/// Behavior-only flag (no UI text). Controls simulation behavior.
const bool kDeviceSimulationMode = true;
