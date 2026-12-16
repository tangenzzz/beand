/// Versions from `GET /api/v1/machine`. The answer also carries the serial
/// number and more; only what is shown is taken.
class MeticulousInfo {
  const MeticulousInfo({this.software, this.firmware});

  factory MeticulousInfo.fromJson(Map<String, dynamic> json) => MeticulousInfo(
    software: _text(json['image_version']) ?? _text(json['software_version']),
    firmware: _text(json['firmware']),
  );

  /// The system image, e.g. "2026M1602-beta" (older images only have a
  /// build date).
  final String? software;

  /// The realtime controller (ESP32), e.g. "0.2.24-494-g26937e98".
  final String? firmware;

  static String? _text(Object? value) {
    final text = value is String ? value.trim() : '';
    return text.isEmpty ? null : text;
  }

  /// One line for the diagnostics log.
  String get summary => [
    if (software != null) 'software $software',
    if (firmware != null) 'firmware $firmware',
  ].join(', ');
}

enum MachineUpdatePhase { downloading, installing, complete, failed }

/// A running system update: event `OSUpdate` and
/// `GET /api/v1/machine/OS_update_status`.
class MachineUpdate {
  const MachineUpdate(this.phase, this.progress);

  final MachineUpdatePhase phase;

  /// 0–100.
  final int progress;

  /// Null when no update is running (IDLE) or the status is unknown.
  static MachineUpdate? fromJson(Object? json) {
    if (json is! Map) return null;
    final phase = switch (json['status']) {
      'DOWNLOADING' => MachineUpdatePhase.downloading,
      'INSTALLING' => MachineUpdatePhase.installing,
      'COMPLETE' => MachineUpdatePhase.complete,
      'FAILED' => MachineUpdatePhase.failed,
      _ => null,
    };
    if (phase == null) return null;
    final progress = json['progress'];
    return MachineUpdate(
      phase,
      progress is num && progress.isFinite ? progress.round().clamp(0, 100) : 0,
    );
  }

  bool get running =>
      phase == MachineUpdatePhase.downloading ||
      phase == MachineUpdatePhase.installing;

  String get label => switch (phase) {
    MachineUpdatePhase.downloading => 'Downloading update',
    MachineUpdatePhase.installing => 'Installing update',
    MachineUpdatePhase.complete => 'Update installed',
    MachineUpdatePhase.failed => 'Update failed',
  };
}
