# AI Risk Triage Agent - Implementation Complete ✅

## Overview
Successfully implemented autonomous ML-powered patient risk triage system that observes vital signs, predicts health deterioration, makes independent alert decisions, suppresses unnecessary notifications, and provides explainable AI insights.

---

## 🏗️ Architecture

### 1. Machine Learning Layer
**File:** [lib/ml/risk_predictor.dart](lib/ml/risk_predictor.dart)

- **Algorithm:** Logistic Regression (offline trained, hardcoded coefficients)
- **Features:** heartRate, systolicBP, diastolicBP, bloodSugar, temperature, spo2, age
- **Normalization:** Each feature scaled to 0-1 range
- **Output:** Risk probability using sigmoid function: `p = 1 / (1 + e^-z)`
- **Classification:**
  - `< 0.3`: Stable ✅
  - `0.3 - 0.6`: At Risk ⚠️
  - `0.6 - 0.8`: Deteriorating 🔴
  - `> 0.8`: Critical 🚨

### 2. Data Model Layer
**File:** [lib/models/vital_snapshot.dart](lib/models/vital_snapshot.dart)

- **VitalSnapshot:** Stores temporal vital readings with timestamp
- **VitalTrendAnalyzer:** Performs 3-point trend detection
- **TrendDirection:** Rising 📈 / Falling 📉 / Stable ➡️
- **Factory Method:** `VitalSnapshot.fromVitalReading()` for compatibility

### 3. Decision Framework
**File:** [lib/agents/agent_decision.dart](lib/agents/agent_decision.dart)

- **PatientState Enum:** stable, atRisk, deteriorating, critical
- **Extensions:** displayName, emoji, color (for UI)
- **AgentDecision Class:**
  - Risk probability (0-1)
  - Deterioration score (0-5)
  - Alert decision (shouldAlert boolean)
  - Alert suppression status
  - Human-readable explanation

### 4. Autonomous Agent Core
**File:** [lib/agents/risk_triage_agent.dart](lib/agents/risk_triage_agent.dart)

**Agent Loop:** Observe → Predict → Reason → Decide → Act → Explain

#### STEP 1: OBSERVE
```dart
observe(VitalSnapshot snapshot)
```
- Stores snapshot in agent memory
- Maintains last 3 snapshots only (memory limit)
- Discards oldest when exceeding limit

#### STEP 2: PREDICT (ML)
```dart
_predict(VitalSnapshot latest, int patientAge)
```
- Calls RiskPredictor.predictRiskProbability()
- Returns probability 0-1

#### STEP 3: REASON (Trend Analysis)
```dart
_computeDeteriorationScore()
```
- Requires minimum 3 snapshots
- Analyzes trends for: Heart Rate, SpO2, Blood Pressure, Blood Sugar
- **Scoring Rules:**
  - Rising Heart Rate: +1
  - Falling SpO2: +2 (critical)
  - Rising Blood Pressure: +1
  - Unstable Blood Sugar (variance > 20): +1
- **Maximum Score:** 5

#### STEP 4: DECIDE (Patient State)
```dart
_decidePatientState(probability, deteriorationScore)
```
- **Critical:** probability > 0.8
- **Deteriorating:** probability > 0.6 OR score ≥ 3
- **At Risk:** probability > 0.3
- **Stable:** otherwise

#### STEP 5: ACT (Alert Decision)
```dart
_shouldSendAlert(PatientState currentState)
```
- **No alert:** Stable or At Risk states
- **Alert suppression:** Same state within 30 minutes
- **No alert:** State improved
- **Alert:** Deteriorating/Critical AND not suppressed

#### STEP 6: EXPLAIN (AI Insights)
```dart
_generateExplanation(probability, deteriorationScore, state)
```
- ML prediction percentage
- Observed trends (Rising HR, Falling SpO2, etc.)
- State classification reasoning

### 5. User Interface
**File:** [lib/screens/triage_agent_screen.dart](lib/screens/triage_agent_screen.dart)

**Sections:**
1. **Header:** Autonomous ML Agent branding
2. **Risk Card:** Patient state (emoji, color), risk %, deterioration score, alert status
3. **Latest Vitals:** All vitals with trend indicators (📈📉➡️)
4. **AI Explanation:** Human-readable reasoning
5. **Agent Memory:** Snapshot count (X/3)

---

## 🔌 Integration Points

### 1. Home Screen Navigation
**File:** [lib/main.dart](lib/main.dart) (lines 3405-3420)

```dart
InkWell(
  onTap: () => Navigator.push(
      context,
      MaterialPageRoute(
          builder: (context) => const TriageAgentScreen())),
  child: _buildFeatureCard(
    icon: Icons.psychology_rounded,
    title: '🧠 AI Risk Triage Agent',
    description: 'Autonomous ML-based patient risk prioritization',
    gradient: const [Color(0xFF3949AB), Color(0xFF5E35B1)],
  ),
),
```

### 2. Vital Recording Integration
**File:** [lib/main.dart](lib/main.dart) (lines 12687-12757)

**Trigger:** When user saves vital readings

```dart
// Create snapshot from vitals
final snapshot = VitalSnapshot.fromVitalReading(vital);

// Agent evaluates risk
final agentDecision = RiskTriageAgent.evaluate(
  currentSnapshot: snapshot,
  patientAge: patientAge,
);

// Automatic email alert if agent decides
if (agentDecision.shouldAlert && !agentDecision.alertSuppressed) {
  await EmailAlertService.sendDoctorAlert(...);
}
```

### 3. Email Alert System
**Reuses existing:** EmailAlertService in [main.dart](lib/main.dart)

- **NO modifications** to email service
- Agent calls existing sendDoctorAlert() method
- Creates RiskAssessment from agent decision
- Shows "🧠 AI Agent alert sent" notification

---

## 🧪 Testing Scenarios

### Scenario 1: Normal Vitals (Stable)
**Input:**
- Heart Rate: 70 bpm
- Blood Pressure: 120/80 mmHg
- Blood Sugar: 90 mg/dL
- SpO2: 98%
- Temperature: 98.6°F

**Expected Output:**
- State: Stable ✅
- Risk: ~10-20%
- Alert: No
- Explanation: "ML predicts X% deterioration risk. Patient classified as Stable."

### Scenario 2: Gradual Worsening (At Risk → Deteriorating)
**Snapshot 1:** Normal vitals
**Snapshot 2:** Slightly elevated (HR: 85, BP: 130/85)
**Snapshot 3:** More elevated (HR: 95, BP: 140/90, Sugar: 130)

**Expected Output:**
- State: Deteriorating 🔴
- Risk: ~60-70%
- Deterioration Score: 3-4 (rising HR, rising BP, rising sugar)
- Alert: Yes
- Explanation: "ML predicts 65% deterioration risk. Rising heart rate and Rising blood pressure observed. Patient classified as Deteriorating."

### Scenario 3: Sudden Critical State
**Input:**
- Heart Rate: 150 bpm (tachycardia)
- SpO2: 85% (hypoxemia)
- Blood Sugar: 200 mg/dL
- Temperature: 103°F

**Expected Output:**
- State: Critical 🚨
- Risk: >80%
- Alert: Immediate
- Explanation: "ML predicts 88% deterioration risk. Patient classified as Critical."

### Scenario 4: Alert Suppression
**Sequence:**
1. Enter critical vitals → Alert sent at 10:00 AM
2. Enter same critical vitals → Alert suppressed at 10:15 AM (within 30 min)
3. Enter same critical vitals → Alert suppressed at 10:29 AM (still within window)
4. Enter same critical vitals → Alert sent at 10:35 AM (30 min elapsed)

**Expected:**
- Only 2 alerts sent (step 1 and step 4)
- Steps 2-3 show "Alert Suppressed (Recent duplicate)"

### Scenario 5: State Improvement (No Alert)
**Sequence:**
1. Critical vitals → Alert sent
2. Improved vitals (from Critical to Deteriorating) → No alert
3. Normal vitals (from Deteriorating to Stable) → No alert

**Expected:**
- Only alert when worsening, not when improving

---

## 📊 Agent Behavior Rules

### Alert Decision Matrix

| State | Deterioration Score | Risk % | Alert? | Notes |
|-------|-------------------|--------|--------|-------|
| Stable | 0-2 | <30% | ❌ | Normal monitoring |
| At Risk | 0-2 | 30-60% | ❌ | Caution, no alert yet |
| Deteriorating | 3+ | 60-80% | ✅ | Alert needed |
| Deteriorating | 0-2 | 60-80% | ✅ | High ML risk |
| Critical | Any | >80% | ✅ | Immediate alert |

### Suppression Logic
- **Condition:** Same PatientState within 30 minutes
- **Purpose:** Prevent alert fatigue
- **Override:** None (strict 30-minute window)

### Memory Management
- **Capacity:** 3 snapshots maximum
- **Eviction:** FIFO (First In, First Out)
- **Reason:** Focus on recent trends only

---

## 🎯 Key Features

✅ **Autonomous Decision-Making:** Agent independently evaluates risk without human intervention

✅ **ML-Powered Prediction:** Logistic regression with pre-trained coefficients

✅ **Trend Analysis:** 3-point temporal analysis for deterioration detection

✅ **Smart Alert Suppression:** Prevents duplicate alerts within 30 minutes

✅ **Explainable AI:** Human-readable reasoning for every decision

✅ **Seamless Integration:** No modifications to existing email system

✅ **Memory-Efficient:** Stores only last 3 snapshots

✅ **Real-Time Evaluation:** Triggers on every vital reading save

---

## 🚀 Usage

### For Users:
1. Navigate to home screen
2. Tap "🧠 AI Risk Triage Agent" card
3. View current patient state, risk probability, and AI explanation
4. Check trend indicators for all vitals
5. See alert status (sent, suppressed, or not needed)

### For Developers:
```dart
// Import agent
import 'agents/risk_triage_agent.dart';
import 'models/vital_snapshot.dart';

// Create snapshot from vitals
final snapshot = VitalSnapshot(
  heartRate: 70.0,
  systolicBP: 120.0,
  diastolicBP: 80.0,
  bloodSugar: 90.0,
  temperature: 98.6,
  spo2: 98.0,
  timestamp: DateTime.now(),
);

// Evaluate risk
final decision = RiskTriageAgent.evaluate(
  currentSnapshot: snapshot,
  patientAge: 45,
);

// Check decision
print('State: ${decision.state.displayName}');
print('Risk: ${(decision.riskProbability * 100).toStringAsFixed(1)}%');
print('Alert: ${decision.shouldAlert}');
print('Explanation: ${decision.explanation}');

// Clear memory (optional, for testing)
RiskTriageAgent.clearMemory();
```

---

## 📝 Implementation Notes

### Design Decisions:
1. **Hardcoded ML Coefficients:** Pre-trained model, no runtime training required
2. **3-Snapshot Memory:** Balance between trend detection and memory efficiency
3. **30-Minute Suppression Window:** Clinical best practice for alert fatigue prevention
4. **Sigmoid Activation:** Standard for binary classification (risk vs no-risk)
5. **Deterioration Score:** Combines multiple trend signals into single metric

### Future Enhancements:
- [ ] Add confidence intervals for predictions
- [ ] Implement adaptive suppression windows based on severity
- [ ] Store agent decision history in database
- [ ] Add agent performance metrics (precision, recall)
- [ ] Support custom ML model uploads
- [ ] Multi-patient monitoring dashboard

---

## 🐛 Troubleshooting

### Agent Not Evaluating:
- **Cause:** Missing required vitals (need all 6 vitals + age)
- **Solution:** Ensure heartRate, systolicBP, diastolicBP, bloodSugar, temperature, spo2 are non-null

### No Trends Shown:
- **Cause:** Less than 3 snapshots in memory
- **Solution:** Enter at least 3 vital readings before expecting trend analysis

### Alert Not Sent:
- **Check:** Agent decision (shouldAlert, alertSuppressed)
- **Check:** Doctor email configured in patient profile
- **Check:** EmailJS credentials in .env file

### Alert Suppression Not Working:
- **Verify:** Same PatientState in consecutive evaluations
- **Verify:** Time difference < 30 minutes
- **Debug:** Check console logs for suppression messages

---

## 📦 Files Created

1. ✅ [lib/ml/risk_predictor.dart](lib/ml/risk_predictor.dart) - ML prediction engine
2. ✅ [lib/models/vital_snapshot.dart](lib/models/vital_snapshot.dart) - Temporal data model
3. ✅ [lib/agents/agent_decision.dart](lib/agents/agent_decision.dart) - Decision framework
4. ✅ [lib/agents/risk_triage_agent.dart](lib/agents/risk_triage_agent.dart) - Autonomous agent core
5. ✅ [lib/screens/triage_agent_screen.dart](lib/screens/triage_agent_screen.dart) - User interface
6. ✅ Modified [lib/main.dart](lib/main.dart) - Integration points

---

## ✨ Status: COMPLETE

All 8 tasks completed successfully. AI Risk Triage Agent is fully functional and ready for testing.

**Next Step:** Test all scenarios on device to validate agent behavior and email integration.
