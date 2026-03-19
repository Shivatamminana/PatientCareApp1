import '../models/vital_snapshot.dart';

/// Agent Memory - Maintains short-term memory of vital snapshots
/// This enables the agent to detect trends over time (OBSERVE → REMEMBER)
class AgentMemory {
  // Singleton pattern
  static final AgentMemory instance = AgentMemory._internal();
  factory AgentMemory() => instance;
  AgentMemory._internal();

  // Store last 3 vital snapshots
  final List<VitalSnapshot> _history = [];
  static const int _maxHistorySize = 3;

  /// Add new vital snapshot to memory (REMEMBER step)
  /// Automatically removes oldest if more than 3
  void addSnapshot(VitalSnapshot snapshot) {
    _history.add(snapshot);

    // Keep only last 3 snapshots
    if (_history.length > _maxHistorySize) {
      _history.removeAt(0); // Remove oldest
    }

    print(
        '📝 Agent Memory: ${_history.length}/$_maxHistorySize snapshots stored');
    for (int i = 0; i < _history.length; i++) {
      final s = _history[i];
      print(
          '   ${i + 1}) ${s.timestamp.hour}:${s.timestamp.minute.toString().padLeft(2, '0')} - '
          'HR:${s.heartRate.toInt()} BP:${s.systolicBP.toInt()}/${s.diastolicBP.toInt()} '
          'SpO2:${s.spo2.toInt()}%');
    }
  }

  /// Get all stored snapshots (oldest to newest)
  List<VitalSnapshot> getHistory() => List.unmodifiable(_history);

  /// Get latest snapshot
  VitalSnapshot? getLatest() => _history.isEmpty ? null : _history.last;

  /// Get snapshot count
  int get count => _history.length;

  /// Check if enough history for trend analysis (at least 2 readings)
  bool hasEnoughHistory() => _history.length >= 2;

  /// Clear memory (for testing or reset)
  void clear() {
    _history.clear();
    print('🗑️ Agent Memory cleared');
  }

  /// Get trend summary text for display
  String getTrendSummary() {
    if (_history.length < 2) return 'Establishing baseline...';

    final oldest = _history[0];
    final latest = _history.last;

    final hrChange = latest.heartRate - oldest.heartRate;
    final spo2Change = latest.spo2 - oldest.spo2;
    final bpChange = latest.systolicBP - oldest.systolicBP;

    final trends = <String>[];

    if (hrChange > 10) trends.add('HR rising');
    if (hrChange < -10) trends.add('HR falling');
    if (spo2Change < -2) trends.add('SpO₂ dropping');
    if (bpChange > 10) trends.add('BP increasing');
    if (bpChange < -10) trends.add('BP decreasing');

    return trends.isEmpty ? 'Vitals stable' : trends.join(', ');
  }
}
