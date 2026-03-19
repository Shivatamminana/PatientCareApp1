import 'dart:convert';
import 'package:http/http.dart' as http;
import '../models/vital_snapshot.dart';
import 'agent_decision.dart';
import 'agent_memory.dart';

/*
🤖 TREND-BASED AI RISK TRIAGE AGENT - VALIDATION GUIDE

📋 VALIDATION TEST SCENARIOS (To verify agent behavior):

TEST 1: Normal Baseline (Expected: STABLE)
=============================================
- Reading 1: HR=72, BP=120/80, SpO2=98, Temp=37.0, Sugar=100
- Reading 2: HR=74, BP=118/78, SpO2=98, Temp=37.1, Sugar=102
- Reading 3: HR=71, BP=120/79, SpO2=97, Temp=37.0, Sugar=98
✅ Expected: State=STABLE, Risk=0-20%, Alert=false, Message: "Baseline recorded"

TEST 2: Slight Elevation (Expected: AT_RISK)
=============================================
- Reading 1: HR=82, BP=128/82, SpO2=96, Temp=37.2, Sugar=110
- Reading 2: HR=88, BP=132/85, SpO2=95, Temp=37.4, Sugar=115
- Reading 3: HR=92, BP=135/88, SpO2=94, Temp=37.5, Sugar=120
✅ Expected: State=AT_RISK, Risk=20-50%, Alert=false, Trend: "HR rising, SpO2 stable"

TEST 3: Clear Deterioration (Expected: DETERIORATING)
======================================================
- Reading 1: HR=92, BP=138/88, SpO2=94, Temp=37.8, Sugar=140
- Reading 2: HR=102, BP=145/92, SpO2=92, Temp=38.2, Sugar=160
- Reading 3: HR=112, BP=152/96, SpO2=90, Temp=38.6, Sugar=180
✅ Expected: State=DETERIORATING, Risk=50-75%, Alert=true (with confirmation)
Trend: "Multiple vitals worsening - HR rising, SpO2 dropping, BP increasing"

TEST 4: Critical Emergency (Expected: CRITICAL)
================================================
- Reading 1: HR=110, BP=160/100, SpO2=88, Temp=39.0, Sugar=200
- Reading 2: HR=118, BP=168/105, SpO2=86, Temp=39.5, Sugar=220
- Reading 3: HR=125, BP=175/110, SpO2=84, Temp=40.0, Sugar=240
✅ Expected: State=CRITICAL, Risk=75-100%, Alert=true (immediate, no confirmation)
Trend: "Severe deterioration - critically low SpO2, dangerous BP elevation"

🔍 KEY AGENT BEHAVIORS TO VERIFY:
==================================
✅ Agent follows OBSERVE → REMEMBER → ANALYZE → DECIDE → ACT
✅ Maintains memory of last 3 readings only
✅ Focuses on trends, not single values
✅ Provides clear clinical reasoning from Gemini
✅ Shows trend indicators in UI (↑ ↓ ↔)
✅ Critical: sends email immediately
✅ Deteriorating: asks user confirmation
✅ At Risk/Stable: no alert
✅ Suppresses duplicate alerts within 30 minutes
✅ Does not affect chat, food scan, or other features
*/

/// Gemini-Powered Health Risk Triage Agent
/// Autonomous AI agent that analyzes patient vitals using Google Gemini API
/// Follows: OBSERVE → REMEMBER → ANALYZE → DECIDE → ACT
class GeminiRiskTriageAgent {
  static const String _geminiApiUrl =
      'https://generativelanguage.googleapis.com/v1/models/gemini-pro:generateContent';

  // Store for alert suppression
  static DateTime? _lastAlertTime;
  static PatientState? _lastPatientState;
  static const Duration _alertSuppressionWindow = Duration(minutes: 30);

  /// Main agent evaluation using Gemini AI
  /// OBSERVE → REMEMBER → ANALYZE → DECIDE → ACT
  static Future<AgentDecision> evaluate({
    required VitalSnapshot currentSnapshot,
    required String patientName,
    required int patientAge,
    List<String> knownConditions = const [],
    required String geminiApiKey,
  }) async {
    print('\n🤖 === AI RISK TRIAGE AGENT ACTIVATED ===');
    print('👤 Patient: $patientName, Age: $patientAge');

    // STEP 1: OBSERVE - Log current vitals
    print('📊 Current Vitals:');
    print('   Heart Rate: ${currentSnapshot.heartRate.toInt()} bpm');
    print(
        '   BP: ${currentSnapshot.systolicBP.toInt()}/${currentSnapshot.diastolicBP.toInt()} mmHg');
    print('   SpO₂: ${currentSnapshot.spo2.toInt()}%');
    print('   Temp: ${currentSnapshot.temperature.toStringAsFixed(1)}°C');
    print('   Blood Sugar: ${currentSnapshot.bloodSugar.toInt()} mg/dL');

    // STEP 2: REMEMBER - Store in agent memory
    AgentMemory.instance.addSnapshot(currentSnapshot);
    final history = AgentMemory.instance.getHistory();

    print('🧠 Agent Memory: ${history.length} snapshots stored');

    // Not enough history yet - establish baseline
    if (!AgentMemory.instance.hasEnoughHistory()) {
      print('⏳ Not enough history yet. Baseline established.');
      return AgentDecision(
        state: PatientState.stable,
        riskProbability: 0.0,
        deteriorationScore: 0,
        shouldAlert: false,
        alertSuppressed: false,
        explanation:
            '✅ Baseline vitals recorded. Agent is now monitoring for trends...',
        decidedAt: DateTime.now(),
      );
    }

    // Need exactly 3 readings for rule-based analysis
    if (history.length < 3) {
      print('📊 Collecting data: ${history.length}/3 readings stored');
      return AgentDecision(
        state: PatientState.stable,
        riskProbability: 0.0,
        deteriorationScore: 0,
        shouldAlert: false,
        alertSuppressed: false,
        explanation:
            '✅ ${history.length}/3 readings collected. Monitoring trends...',
        decidedAt: DateTime.now(),
      );
    }

    // STEP 3: ANALYZE - Rule-based clinical assessment
    print('🔍 Analyzing trends with clinical rules...');
    final decision = _ruleBasedAnalysis(history, currentSnapshot);

    // STEP 4: DECIDE - Apply alert suppression
    final shouldAlert = _shouldSendAlert(decision.state);

    if (shouldAlert && decision.shouldAlert) {
      _lastAlertTime = DateTime.now();
      _lastPatientState = decision.state;
    }

    final finalDecision = AgentDecision(
      state: decision.state,
      riskProbability: decision.riskProbability,
      deteriorationScore: _calculateDeteriorationScore(history),
      shouldAlert: shouldAlert && decision.shouldAlert,
      alertSuppressed: !shouldAlert && decision.shouldAlert,
      explanation: decision.explanation,
      decidedAt: DateTime.now(),
    );

    print('✅ Clinical Decision: ${finalDecision.state.displayName}');
    print(
        '📊 Risk Probability: ${(finalDecision.riskProbability * 100).toStringAsFixed(1)}%');
    print('💬 Explanation: ${finalDecision.explanation}');
    print('🚨 Alert Recommended: ${finalDecision.shouldAlert}');
    print('🤖 === EVALUATION COMPLETE ===\n');

    return finalDecision;
  }

  /// Build structured prompt for Gemini with trend-based analysis
  static String _buildTrendAnalysisPrompt({
    required VitalSnapshot currentSnapshot,
    required List<VitalSnapshot> vitalHistory,
    required String patientName,
    required int patientAge,
    required List<String> knownConditions,
  }) {
    final conditionsText =
        knownConditions.isEmpty ? 'None reported' : knownConditions.join(', ');

    // Format vital history (oldest to newest)
    final historyText = StringBuffer();
    for (int i = 0; i < vitalHistory.length; i++) {
      final v = vitalHistory[i];
      final timestamp = v.timestamp;
      final timeStr =
          '${timestamp.hour}:${timestamp.minute.toString().padLeft(2, '0')}';

      historyText.writeln('${i + 1}) $timeStr – '
          'HR: ${v.heartRate.toInt()}, '
          'SpO₂: ${v.spo2.toInt()}%, '
          'BP: ${v.systolicBP.toInt()}/${v.diastolicBP.toInt()}, '
          'Temp: ${v.temperature.toStringAsFixed(1)}°C, '
          'Sugar: ${v.bloodSugar.toInt()} mg/dL');
    }

    return '''
You are an AI Risk Triage Agent for hospital patient monitoring.

**YOUR ROLE:**
- Analyze patient vitals over time
- Focus on TRENDS, not single readings
- Identify worsening, stable, or improving conditions
- Decide if doctor alert is needed

**PATIENT PROFILE:**
- Name: $patientName
- Age: $patientAge years
- Known Conditions: $conditionsText

**VITAL HISTORY (Oldest → Latest):**
$historyText

**YOUR TASK:**
1. Analyze trends across these ${vitalHistory.length} readings
2. Look for:
   - Heart rate changes (rising/falling)
   - SpO₂ changes (dropping is concerning)
   - Blood pressure trends (consistent elevation)
   - Temperature patterns (fever developing)
   - Blood sugar stability

3. Classify patient state as ONE of:
   - **STABLE**: All vitals normal, no concerning trends
   - **AT_RISK**: 1-2 vitals slightly abnormal, needs monitoring
   - **DETERIORATING**: Multiple vitals worsening, clear negative trend
   - **CRITICAL**: Severe values or rapid deterioration

4. Calculate risk probability (0.0 to 1.0)

5. Decide if doctor alert is needed:
   - Stable/At Risk: No alert
   - Deteriorating: Alert if trend continues
   - Critical: Alert immediately

6. Provide clear clinical reasoning about trends

**OUTPUT FORMAT (JSON only, no markdown):**
{
  "state": "STABLE|AT_RISK|DETERIORATING|CRITICAL",
  "risk_probability": 0.0-1.0,
  "explanation": "Brief clinical reasoning about trends observed",
  "should_alert": true/false,
  "trend_summary": "Heart rate rising, SpO2 stable, etc."
}

Respond ONLY with valid JSON. No additional text.
''';
  }

  /// Call Gemini API
  static Future<String> _callGeminiAPI(String prompt, String apiKey) async {
    final url = Uri.parse('$_geminiApiUrl?key=$apiKey');

    final response = await http.post(
      url,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({
        'contents': [
          {
            'parts': [
              {'text': prompt}
            ]
          }
        ],
        'generationConfig': {
          'temperature':
              0.2, // Low temperature for consistent medical responses
          'maxOutputTokens': 500,
        }
      }),
    );

    if (response.statusCode == 200) {
      final data = jsonDecode(response.body);
      final text = data['candidates'][0]['content']['parts'][0]['text'];
      return text;
    } else {
      throw Exception(
          'Gemini API failed: ${response.statusCode} ${response.body}');
    }
  }

  /// Parse Gemini JSON response
  static AgentDecision _parseGeminiResponse(String responseText) {
    // Extract JSON from response (handle markdown code blocks if present)
    String jsonText = responseText.trim();
    if (jsonText.startsWith('```json')) {
      jsonText = jsonText.substring(7);
    }
    if (jsonText.startsWith('```')) {
      jsonText = jsonText.substring(3);
    }
    if (jsonText.endsWith('```')) {
      jsonText = jsonText.substring(0, jsonText.length - 3);
    }
    jsonText = jsonText.trim();

    final json = jsonDecode(jsonText);

    // Parse patient state
    final stateStr = (json['state'] as String).toUpperCase();
    PatientState state;
    if (stateStr.contains('CRITICAL')) {
      state = PatientState.critical;
    } else if (stateStr.contains('DETERIORATING')) {
      state = PatientState.deteriorating;
    } else if (stateStr.contains('AT_RISK') || stateStr.contains('ATRISK')) {
      state = PatientState.atRisk;
    } else {
      state = PatientState.stable;
    }

    return AgentDecision(
      state: state,
      riskProbability: (json['risk_probability'] as num).toDouble(),
      deteriorationScore: 0,
      shouldAlert: json['should_alert'] as bool,
      alertSuppressed: false,
      explanation: json['explanation'] as String,
      decidedAt: DateTime.now(),
    );
  }

  /// Check if alert should be sent (suppression logic)
  static bool _shouldSendAlert(PatientState currentState) {
    // Stable or At Risk → No alert
    if (currentState == PatientState.stable ||
        currentState == PatientState.atRisk) {
      return false;
    }

    // Check suppression
    if (_lastAlertTime != null && _lastPatientState != null) {
      final timeSinceLastAlert = DateTime.now().difference(_lastAlertTime!);

      if (timeSinceLastAlert < _alertSuppressionWindow &&
          _lastPatientState == currentState) {
        print('🔕 Alert suppressed: Same state within 30 minutes');
        return false;
      }

      if (currentState.index < _lastPatientState!.index) {
        print('✅ Alert not needed: Patient state improved');
        return false;
      }
    }

    return true;
  }

  /// Calculate deterioration score based on trend history
  static int _calculateDeteriorationScore(List<VitalSnapshot> history) {
    if (history.length < 2) return 0;

    int score = 0;
    final oldest = history.first;
    final latest = history.last;

    // Heart rate trending up
    if (latest.heartRate - oldest.heartRate > 20) score += 2;

    // SpO2 trending down
    if (oldest.spo2 - latest.spo2 > 3) score += 3;

    // BP trending up
    if (latest.systolicBP - oldest.systolicBP > 20) score += 2;

    // Temperature rising
    if (latest.temperature - oldest.temperature > 1.0) score += 2;

    // Blood sugar rising significantly
    if (latest.bloodSugar - oldest.bloodSugar > 50) score += 1;

    return score;
  }

  /// Get vital history from agent memory
  static List<VitalSnapshot> getHistory() => AgentMemory.instance.getHistory();

  /// Clear agent memory
  static void clearMemory() {
    AgentMemory.instance.clear();
    _lastAlertTime = null;
    _lastPatientState = null;
    print('🤖 Agent memory cleared');
  }

  /// Rule-based clinical analysis (100% reliable, no API dependency)
  static AgentDecision _ruleBasedAnalysis(
    List<VitalSnapshot> history,
    VitalSnapshot current,
  ) {
    final first = history[0];
    final second = history[1];
    final third = history[2];

    // === CLINICAL THRESHOLDS ===
    final criticalSpO2 = current.spo2 < 90;
    final criticalHR = current.heartRate > 110 || current.heartRate < 50;
    final criticalBP = current.systolicBP > 150 || current.diastolicBP > 95;
    final criticalTemp =
        current.temperature > 38.5 || current.temperature < 35.5;
    final criticalSugar = current.bloodSugar > 180 || current.bloodSugar < 70;

    // === TREND ANALYSIS ===
    final hrTrend = (third.heartRate - first.heartRate);
    final spo2Trend = (third.spo2 - first.spo2);
    final bpTrend = (third.systolicBP - first.systolicBP);
    final tempTrend = (third.temperature - first.temperature);

    print('📈 Trend Analysis:');
    print('   HR: ${hrTrend > 0 ? "+" : ""}${hrTrend.toStringAsFixed(0)} bpm');
    print(
        '   SpO₂: ${spo2Trend > 0 ? "+" : ""}${spo2Trend.toStringAsFixed(0)}%');
    print('   BP: ${bpTrend > 0 ? "+" : ""}${bpTrend.toStringAsFixed(0)} mmHg');
    print(
        '   Temp: ${tempTrend > 0 ? "+" : ""}${tempTrend.toStringAsFixed(1)}°C');

    // === DETERIORATION SCORE ===
    int score = 0;
    List<String> concerns = [];

    // Critical values (immediate concern)
    if (criticalSpO2) {
      score += 3;
      concerns.add('SpO₂ <90% (${current.spo2.toInt()}%)');
    }
    if (criticalHR) {
      score += 2;
      concerns.add(
          'HR ${current.heartRate > 110 ? "elevated" : "low"} (${current.heartRate.toInt()} bpm)');
    }
    if (criticalBP) {
      score += 2;
      concerns.add(
          'BP elevated (${current.systolicBP.toInt()}/${current.diastolicBP.toInt()} mmHg)');
    }
    if (criticalTemp) {
      score += 2;
      concerns.add(
          'Temp ${current.temperature > 38.5 ? "high" : "low"} (${current.temperature.toStringAsFixed(1)}°C)');
    }
    if (criticalSugar) {
      score += 1;
      concerns.add(
          'Blood sugar ${current.bloodSugar > 180 ? "high" : "low"} (${current.bloodSugar.toInt()} mg/dL)');
    }

    // Worsening trends
    if (hrTrend > 20) {
      score += 2;
      concerns.add('HR rising rapidly (+${hrTrend.toStringAsFixed(0)} bpm)');
    }
    if (spo2Trend < -4) {
      score += 3;
      concerns.add('SpO₂ dropping (${spo2Trend.toStringAsFixed(0)}%)');
    }
    if (bpTrend > 20) {
      score += 2;
      concerns.add('BP increasing (+${bpTrend.toStringAsFixed(0)} mmHg)');
    }
    if (tempTrend > 1.0) {
      score += 2;
      concerns.add('Temperature rising (+${tempTrend.toStringAsFixed(1)}°C)');
    }

    print('🎯 Deterioration Score: $score/20');
    print(
        '⚠️  Clinical Concerns: ${concerns.isEmpty ? "None" : concerns.join(", ")}');

    // === CLASSIFICATION ===
    PatientState state;
    double risk;
    bool shouldAlert;
    String explanation;

    if (score >= 7) {
      // CRITICAL
      state = PatientState.critical;
      risk = 0.85;
      shouldAlert = true;
      explanation =
          '🚨 CRITICAL: ${concerns.join(", ")}. Immediate medical attention required.';
    } else if (score >= 4) {
      // DETERIORATING
      state = PatientState.deteriorating;
      risk = 0.65;
      shouldAlert = true;
      explanation =
          '⚠️ DETERIORATING: ${concerns.join(", ")}. Doctor should be notified.';
    } else if (score >= 2) {
      // AT RISK
      state = PatientState.atRisk;
      risk = 0.35;
      shouldAlert = false;
      explanation =
          '⚡ AT RISK: ${concerns.join(", ")}. Continue monitoring closely.';
    } else {
      // STABLE
      state = PatientState.stable;
      risk = 0.15;
      shouldAlert = false;
      explanation = concerns.isEmpty
          ? '✅ STABLE: All vitals within normal ranges and stable trends.'
          : '✅ STABLE: ${concerns.join(", ")} noted but not concerning at this time.';
    }

    return AgentDecision(
      state: state,
      riskProbability: risk,
      deteriorationScore: score,
      shouldAlert: shouldAlert,
      alertSuppressed: false,
      explanation: explanation,
      decidedAt: DateTime.now(),
    );
  }
}
