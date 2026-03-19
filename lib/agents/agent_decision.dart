import 'package:flutter/material.dart';

/// Patient State determined by AI Agent
enum PatientState {
  stable,
  atRisk,
  deteriorating,
  critical,
}

/// Extension for patient state properties
extension PatientStateExtension on PatientState {
  String get displayName {
    switch (this) {
      case PatientState.stable:
        return 'Stable';
      case PatientState.atRisk:
        return 'At Risk';
      case PatientState.deteriorating:
        return 'Deteriorating';
      case PatientState.critical:
        return 'Critical';
    }
  }

  String get emoji {
    switch (this) {
      case PatientState.stable:
        return '✅';
      case PatientState.atRisk:
        return '⚠️';
      case PatientState.deteriorating:
        return '🔴';
      case PatientState.critical:
        return '🚨';
    }
  }

  Color get color {
    switch (this) {
      case PatientState.stable:
        return Colors.green; // Green
      case PatientState.atRisk:
        return Colors.orange; // Orange
      case PatientState.deteriorating:
        return Colors.deepOrange; // Deep Orange
      case PatientState.critical:
        return Colors.red; // Red
    }
  }
}

/// Agent Decision Output
class AgentDecision {
  final PatientState state;
  final double riskProbability;
  final int deteriorationScore;
  final bool shouldAlert;
  final bool alertSuppressed;
  final String explanation;
  final DateTime decidedAt;

  AgentDecision({
    required this.state,
    required this.riskProbability,
    required this.deteriorationScore,
    required this.shouldAlert,
    required this.alertSuppressed,
    required this.explanation,
    required this.decidedAt,
  });

  /// Get alert status message
  String get alertStatus {
    if (!shouldAlert) {
      return 'No Alert Required';
    } else if (alertSuppressed) {
      return 'Alert Suppressed (Recent duplicate)';
    } else {
      return 'Alert Sent Successfully';
    }
  }

  /// Get alert status color
  String get alertStatusColor {
    if (!shouldAlert) {
      return '#4CAF50'; // Green
    } else if (alertSuppressed) {
      return '#FFC107'; // Amber
    } else {
      return '#2196F3'; // Blue
    }
  }
}
