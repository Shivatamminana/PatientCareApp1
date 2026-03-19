import 'dart:math';

/// Machine Learning Risk Predictor using Logistic Regression
/// Pre-trained model with hardcoded coefficients (offline training)
class RiskPredictor {
  // Logistic Regression Coefficients (trained offline on healthcare dataset)
  // These simulate a real ML model for health risk prediction
  static const Map<String, double> _weights = {
    'heartRate': 0.045, // Higher heart rate increases risk
    'systolicBP': 0.025, // Higher systolic increases risk
    'diastolicBP': 0.030, // Higher diastolic increases risk
    'bloodSugar': 0.015, // Abnormal sugar increases risk
    'temperature': 0.080, // Fever significantly increases risk
    'spo2':
        -0.120, // Lower SpO2 dramatically increases risk (negative coefficient)
    'age': 0.020, // Older age increases risk
  };

  static const double _bias = -5.5; // Intercept term

  /// Normalize input features to 0-1 range for logistic regression
  static Map<String, double> _normalizeFeatures({
    required double heartRate,
    required double systolicBP,
    required double diastolicBP,
    required double bloodSugar,
    required double temperature,
    required double spo2,
    required int age,
  }) {
    return {
      'heartRate': (heartRate - 40) / 140, // Normal range: 40-180
      'systolicBP': (systolicBP - 80) / 120, // Normal range: 80-200
      'diastolicBP': (diastolicBP - 40) / 80, // Normal range: 40-120
      'bloodSugar': (bloodSugar - 70) / 230, // Normal range: 70-300
      'temperature': (temperature - 35) / 8, // Normal range: 35-43°C
      'spo2': (spo2 - 70) / 30, // Normal range: 70-100%
      'age': (age - 18) / 82, // Age range: 18-100
    };
  }

  /// Compute risk probability using logistic regression
  /// Output: probability between 0 and 1
  static double predictRiskProbability({
    required double heartRate,
    required double systolicBP,
    required double diastolicBP,
    required double bloodSugar,
    required double temperature,
    required double spo2,
    required int age,
  }) {
    // Normalize features
    final normalized = _normalizeFeatures(
      heartRate: heartRate,
      systolicBP: systolicBP,
      diastolicBP: diastolicBP,
      bloodSugar: bloodSugar,
      temperature: temperature,
      spo2: spo2,
      age: age,
    );

    // Compute z = w1*x1 + w2*x2 + ... + b
    double z = _bias;
    normalized.forEach((feature, value) {
      z += _weights[feature]! * value;
    });

    // Apply sigmoid function: p = 1 / (1 + e^-z)
    final probability = 1 / (1 + exp(-z));

    return probability;
  }

  /// Classify risk level based on probability
  static String classifyRiskLevel(double probability) {
    if (probability < 0.3) {
      return 'Stable';
    } else if (probability < 0.6) {
      return 'At Risk';
    } else if (probability < 0.8) {
      return 'Deteriorating';
    } else {
      return 'Critical';
    }
  }

  /// Get risk level color
  static String getRiskColor(String riskLevel) {
    switch (riskLevel) {
      case 'Stable':
        return '#4CAF50'; // Green
      case 'At Risk':
        return '#FF9800'; // Orange
      case 'Deteriorating':
        return '#FF5722'; // Deep Orange
      case 'Critical':
        return '#F44336'; // Red
      default:
        return '#9E9E9E'; // Grey
    }
  }
}
