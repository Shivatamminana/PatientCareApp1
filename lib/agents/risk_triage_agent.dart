import '../ml/risk_predictor.dart';
import '../models/vital_snapshot.dart';
import 'agent_decision.dart';

/// Health Risk Triage Agent - Autonomous AI Agent
/// Follows: Observe → Predict → Reason → Decide → Act → Explain loop
class RiskTriageAgent {
  // Agent Memory: Store last 3 vital snapshots only
  static final List<VitalSnapshot> _vitalHistory = [];
  static const int _maxHistorySize = 3;

  // Alert Suppression State
  static DateTime? _lastAlertTime;
  static PatientState? _lastPatientState;
  static const Duration _alertSuppressionWindow = Duration(minutes: 30);

  /// STEP 1: OBSERVE - Record new vital snapshot
  static void observe(VitalSnapshot snapshot) {
    _vitalHistory.add(snapshot);

    // Keep only last 3 snapshots (agent memory limit)
    if (_vitalHistory.length > _maxHistorySize) {
      _vitalHistory.removeAt(0); // Discard oldest
    }

    print('🧠 Agent Observed: ${_vitalHistory.length} snapshots in memory');
  }

  /// STEP 2: PREDICT - Use ML to compute risk probability
  static double _predict(VitalSnapshot latest, int patientAge) {
    final probability = RiskPredictor.predictRiskProbability(
      heartRate: latest.heartRate,
      systolicBP: latest.systolicBP,
      diastolicBP: latest.diastolicBP,
      bloodSugar: latest.bloodSugar,
      temperature: latest.temperature,
      spo2: latest.spo2,
      age: patientAge,
    );

    print('🧠 ML Prediction: ${(probability * 100).toStringAsFixed(1)}% risk');
    return probability;
  }

  /// STEP 3: REASON - Analyze trends and compute deterioration score
  static int _computeDeteriorationScore() {
    if (_vitalHistory.length < 3) {
      return 0; // Insufficient data for trend analysis
    }

    int score = 0;

    // Extract vital sequences
    final heartRates = _vitalHistory.map((s) => s.heartRate).toList();
    final spo2Values = _vitalHistory.map((s) => s.spo2).toList();
    final systolicValues = _vitalHistory.map((s) => s.systolicBP).toList();
    final sugarValues = _vitalHistory.map((s) => s.bloodSugar).toList();

    // Analyze trends
    final hrTrend = VitalTrendAnalyzer.analyzeTrend(heartRates);
    final spo2Trend = VitalTrendAnalyzer.analyzeTrend(spo2Values);
    final bpTrend = VitalTrendAnalyzer.analyzeTrend(systolicValues);

    // Deterioration scoring rules
    if (hrTrend == TrendDirection.rising) {
      score += 1; // Rising heart rate is concerning
    }

    if (spo2Trend == TrendDirection.falling) {
      score += 2; // Falling SpO2 is very concerning
    }

    if (bpTrend == TrendDirection.rising) {
      score += 1; // Rising BP indicates stress
    }

    // Check blood sugar instability
    final sugarVariance = _computeVariance(sugarValues);
    if (sugarVariance > 20) {
      score += 1; // Unstable sugar levels
    }

    print('🧠 Deterioration Score: $score/5');
    return score;
  }

  /// Helper: Compute variance for detecting instability
  static double _computeVariance(List<double> values) {
    if (values.isEmpty) return 0;
    final mean = values.reduce((a, b) => a + b) / values.length;
    final variance =
        values.map((v) => (v - mean) * (v - mean)).reduce((a, b) => a + b) /
            values.length;
    return variance;
  }

  /// STEP 4: DECIDE - Make autonomous decision about patient state
  static PatientState _decidePatientState(
      double probability, int deteriorationScore) {
    // Critical condition
    if (probability > 0.8) {
      return PatientState.critical;
    }

    // Deteriorating (either high probability OR high deterioration score)
    if (probability > 0.6 || deteriorationScore >= 3) {
      return PatientState.deteriorating;
    }

    // At risk
    if (probability > 0.3) {
      return PatientState.atRisk;
    }

    // Stable
    return PatientState.stable;
  }

  /// STEP 5: ACT - Decide whether to send alert (with suppression logic)
  static bool _shouldSendAlert(PatientState currentState) {
    // Stable or At Risk → No alert needed
    if (currentState == PatientState.stable ||
        currentState == PatientState.atRisk) {
      return false;
    }

    // Deteriorating → Recommend alert
    // Critical → Immediate alert

    // Check alert suppression rules
    if (_lastAlertTime != null && _lastPatientState != null) {
      final timeSinceLastAlert = DateTime.now().difference(_lastAlertTime!);

      // If same state within suppression window → suppress
      if (timeSinceLastAlert < _alertSuppressionWindow &&
          _lastPatientState == currentState) {
        print('🔕 Alert suppressed: Same state within 30 minutes');
        return false;
      }

      // If state improved → don't alert
      if (currentState.index < _lastPatientState!.index) {
        print('✅ Alert not needed: Patient state improved');
        return false;
      }
    }

    // Alert is needed
    return true;
  }

  /// STEP 6: EXPLAIN - Generate human-readable explanation
  static String _generateExplanation({
    required double probability,
    required int deteriorationScore,
    required PatientState state,
  }) {
    final probPercent = (probability * 100).toStringAsFixed(0);

    String explanation = '🧠 ML predicts $probPercent% deterioration risk.';

    // Add trend insights
    if (_vitalHistory.length >= 3) {
      final trends = _getTrendInsights();
      if (trends.isNotEmpty) {
        explanation += ' $trends';
      }
    }

    // Add state reasoning
    explanation += ' Patient classified as ${state.displayName}.';

    return explanation;
  }

  /// Helper: Get human-readable trend insights
  static String _getTrendInsights() {
    final insights = <String>[];

    final heartRates = _vitalHistory.map((s) => s.heartRate).toList();
    final spo2Values = _vitalHistory.map((s) => s.spo2).toList();

    final hrTrend = VitalTrendAnalyzer.analyzeTrend(heartRates);
    final spo2Trend = VitalTrendAnalyzer.analyzeTrend(spo2Values);

    if (hrTrend == TrendDirection.rising) {
      insights.add('Rising heart rate');
    }

    if (spo2Trend == TrendDirection.falling) {
      insights.add('Falling SpO₂');
    }

    if (insights.isEmpty) {
      return '';
    }

    return insights.join(' and ') + ' observed over recent readings.';
  }

  /// MAIN AGENT LOOP: Observe → Predict → Reason → Decide → Act → Explain
  static AgentDecision evaluate({
    required VitalSnapshot currentSnapshot,
    required int patientAge,
  }) {
    print('\n🧠 === AGENT EVALUATION STARTED ===');

    // STEP 1: Observe
    observe(currentSnapshot);

    // STEP 2: Predict (ML)
    final riskProbability = _predict(currentSnapshot, patientAge);

    // STEP 3: Reason (Trend Analysis)
    final deteriorationScore = _computeDeteriorationScore();

    // STEP 4: Decide (Patient State)
    final patientState =
        _decidePatientState(riskProbability, deteriorationScore);
    print('🧠 Decision: ${patientState.displayName}');

    // STEP 5: Act (Alert Decision)
    final shouldAlert = _shouldSendAlert(patientState);
    final alertSuppressed = (patientState == PatientState.deteriorating ||
            patientState == PatientState.critical) &&
        !shouldAlert;

    // Update alert suppression state
    if (shouldAlert) {
      _lastAlertTime = DateTime.now();
      _lastPatientState = patientState;
    }

    // STEP 6: Explain
    final explanation = _generateExplanation(
      probability: riskProbability,
      deteriorationScore: deteriorationScore,
      state: patientState,
    );

    print('🧠 === AGENT EVALUATION COMPLETE ===\n');

    return AgentDecision(
      state: patientState,
      riskProbability: riskProbability,
      deteriorationScore: deteriorationScore,
      shouldAlert: shouldAlert,
      alertSuppressed: alertSuppressed,
      explanation: explanation,
      decidedAt: DateTime.now(),
    );
  }

  /// Get current history for UI display
  static List<VitalSnapshot> getHistory() => List.from(_vitalHistory);

  /// Clear agent memory (for testing or new patient)
  static void clearMemory() {
    _vitalHistory.clear();
    _lastAlertTime = null;
    _lastPatientState = null;
    print('🧠 Agent memory cleared');
  }
}
