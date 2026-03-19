/// Model for storing a snapshot of patient vitals at a specific time
class VitalSnapshot {
  final double heartRate;
  final double systolicBP;
  final double diastolicBP;
  final double bloodSugar;
  final double temperature;
  final double spo2;
  final DateTime timestamp;

  VitalSnapshot({
    required this.heartRate,
    required this.systolicBP,
    required this.diastolicBP,
    required this.bloodSugar,
    required this.temperature,
    required this.spo2,
    required this.timestamp,
  });

  /// Create from existing VitalReading model
  factory VitalSnapshot.fromVitalReading(dynamic vitalReading) {
    return VitalSnapshot(
      heartRate: vitalReading.heartRate?.toDouble() ?? 0.0,
      systolicBP: vitalReading.systolicBP?.toDouble() ?? 0.0,
      diastolicBP: vitalReading.diastolicBP?.toDouble() ?? 0.0,
      bloodSugar: vitalReading.bloodSugar?.toDouble() ?? 0.0,
      temperature: vitalReading.temperature?.toDouble() ?? 0.0,
      spo2: vitalReading.spo2?.toDouble() ?? 0.0,
      timestamp: DateTime.now(),
    );
  }

  /// Check if all vitals are available
  bool isComplete() {
    return heartRate > 0 &&
        systolicBP > 0 &&
        diastolicBP > 0 &&
        bloodSugar > 0 &&
        temperature > 0 &&
        spo2 > 0;
  }

  @override
  String toString() {
    return 'VitalSnapshot(HR:$heartRate, BP:$systolicBP/$diastolicBP, Sugar:$bloodSugar, Temp:$temperature, SpO2:$spo2, @${timestamp.hour}:${timestamp.minute})';
  }
}

/// Trend direction for a vital sign
enum TrendDirection {
  rising,
  falling,
  stable,
}

/// Analyzes trends across multiple vital snapshots
class VitalTrendAnalyzer {
  /// Analyze trend for a specific vital across snapshots
  /// Requires at least 3 snapshots
  static TrendDirection analyzeTrend(List<double> values) {
    if (values.length < 3) return TrendDirection.stable;

    final value1 = values[0]; // Oldest
    final value2 = values[1];
    final value3 = values[2]; // Latest

    // Rising: consistent increase
    if (value3 > value2 && value2 > value1) {
      return TrendDirection.rising;
    }
    // Falling: consistent decrease
    else if (value3 < value2 && value2 < value1) {
      return TrendDirection.falling;
    }
    // Stable or inconsistent
    else {
      return TrendDirection.stable;
    }
  }

  /// Get trend emoji
  static String getTrendEmoji(TrendDirection trend) {
    switch (trend) {
      case TrendDirection.rising:
        return '📈';
      case TrendDirection.falling:
        return '📉';
      case TrendDirection.stable:
        return '➡️';
    }
  }

  /// Get trend description
  static String getTrendDescription(TrendDirection trend) {
    switch (trend) {
      case TrendDirection.rising:
        return 'Rising';
      case TrendDirection.falling:
        return 'Falling';
      case TrendDirection.stable:
        return 'Stable';
    }
  }
}
