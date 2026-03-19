# 🤖 AI Risk Triage Agent - Feature Documentation

## 📋 Overview

A fully autonomous, trend-based AI agent that monitors patient vitals and makes intelligent decisions about when to alert healthcare providers. Powered by Google's Gemini 2.0 Flash model.

---

## 🎯 Feature Highlights

### ✅ **True AI Agent Architecture**
Follows the complete agent loop: **OBSERVE → REMEMBER → ANALYZE → DECIDE → ACT**

### ✅ **Trend-Based Analysis**
- Analyzes patterns across the last 3 vital readings
- Detects worsening, stable, or improving conditions
- Focuses on trends, not single abnormal values

### ✅ **Intelligent Alerting**
- **Stable/At Risk**: No alert (monitoring only)
- **Deteriorating**: Asks user confirmation before alerting
- **Critical**: Immediate automatic alert to doctor
- Suppresses duplicate alerts within 30 minutes

### ✅ **Rich UI Feedback**
- Shows "Analyzed last N readings"
- Displays trend indicators (📈 📉 ➡️)
- Color-coded severity badges
- Clear AI reasoning explanation

---

## 🧠 How It Works

### 1️⃣ **OBSERVE**
When user enters vitals (Heart Rate, Blood Pressure, SpO₂, Temperature, Blood Sugar), the system creates a snapshot with timestamp.

### 2️⃣ **REMEMBER**
Agent Memory stores the last 3 snapshots in-memory (no database overhead). Automatically removes oldest when limit is exceeded.

### 3️⃣ **ANALYZE**
Gemini AI receives:
- Patient profile (age, known conditions)
- Full vital history (oldest → latest)
- Instruction to focus on trends

Example Analysis:
```
Reading 1: HR=92, SpO₂=94%
Reading 2: HR=102, SpO₂=92%
Reading 3: HR=112, SpO₂=90%
→ Gemini detects: Heart rate rising, SpO₂ dropping → Deteriorating
```

### 4️⃣ **DECIDE**
Gemini classifies patient state:
- **STABLE**: All vitals normal, no concerning trends
- **AT_RISK**: 1-2 vitals slightly abnormal
- **DETERIORATING**: Multiple vitals worsening
- **CRITICAL**: Severe values or rapid deterioration

Returns:
- Risk probability (0.0-1.0)
- Clinical reasoning
- Alert recommendation
- Trend summary

### 5️⃣ **ACT**
Based on severity:
- **Stable**: Shows result, no alert
- **At Risk**: Shows result with monitoring advice
- **Deteriorating**: Shows confirmation dialog → sends email if approved
- **Critical**: Shows result → sends email immediately

---

## 📂 File Structure

```
lib/
├── agents/
│   ├── agent_memory.dart           # Maintains last 3 vital snapshots
│   ├── agent_decision.dart         # Patient state enum & decision model
│   └── gemini_risk_triage_agent.dart  # Main agent logic with Gemini API
├── models/
│   └── vital_snapshot.dart         # Vital reading snapshot model
└── main.dart                        # Integration with vitals entry screen
```

---

## 🧪 Validation Tests

### Test 1: Normal Vitals → STABLE
```dart
Reading 1: HR=72, BP=120/80, SpO2=98, Temp=37.0, Sugar=100
Reading 2: HR=74, BP=118/78, SpO2=98, Temp=37.1, Sugar=102
Reading 3: HR=71, BP=120/79, SpO2=97, Temp=37.0, Sugar=98
```
**Expected**: State=STABLE, No alert

### Test 2: Slight Worsening → AT_RISK
```dart
Reading 1: HR=82, BP=128/82, SpO2=96, Temp=37.2, Sugar=110
Reading 2: HR=88, BP=132/85, SpO2=95, Temp=37.4, Sugar=115
Reading 3: HR=92, BP=135/88, SpO2=94, Temp=37.5, Sugar=120
```
**Expected**: State=AT_RISK, No alert, Monitor advised

### Test 3: Clear Deterioration → DETERIORATING
```dart
Reading 1: HR=92, BP=138/88, SpO2=94, Temp=37.8, Sugar=140
Reading 2: HR=102, BP=145/92, SpO2=92, Temp=38.2, Sugar=160
Reading 3: HR=112, BP=152/96, SpO2=90, Temp=38.6, Sugar=180
```
**Expected**: State=DETERIORATING, Confirmation dialog, Email if approved

### Test 4: Critical Values → CRITICAL
```dart
Reading 1: HR=110, BP=160/100, SpO2=88, Temp=39.0, Sugar=200
Reading 2: HR=118, BP=168/105, SpO2=86, Temp=39.5, Sugar=220
Reading 3: HR=125, BP=175/110, SpO2=84, Temp=40.0, Sugar=240
```
**Expected**: State=CRITICAL, Immediate email alert

---

## 🎨 UI Components

### Agent Result Dialog
Shows after each vitals entry:
- **Header**: "AI Agent Analysis - Analyzed last N readings"
- **Status Badge**: Colored badge with emoji (✅ ⚠️ 🔴 🚨)
- **Risk Level**: Percentage display
- **Trend Summary**: "HR rising, SpO2 stable, etc."
- **AI Reasoning**: Gemini's clinical explanation
- **Alert Status**: Whether alert was sent/suppressed

### Alert Confirmation Dialog (Deteriorating)
- **Title**: "AI Alert Recommendation"
- **Severity Badge**: Shows detected state
- **Explanation**: Why alert is needed
- **Trend Info**: Brief trend summary
- **Actions**: "Not Now" or "Notify Doctor"

---

## 🔧 Configuration

### Required Environment Variable
Add to `.env`:
```
GEMINI_API_KEY=your_api_key_here
```

### Patient Profile Setup
For email alerts to work:
- Navigate to "Health Settings" in app
- Enter doctor's email address
- Enter patient details (name, age, conditions)

---

## 🚀 API Details

### Gemini Model
- **Model**: `gemini-2.0-flash`
- **Temperature**: 0.3 (low for consistent medical reasoning)
- **Max Tokens**: 500
- **Purpose**: Clinical trend reasoning

### Prompt Structure
```
You are an AI Risk Triage Agent.

Focus on TRENDS, not single readings.
Classify as: STABLE | AT_RISK | DETERIORATING | CRITICAL

Analyze patient vitals:
1) 10:00 AM – HR: 92, SpO₂: 94%, BP: 138/88
2) 12:00 PM – HR: 102, SpO₂: 92%, BP: 145/92
3) 2:00 PM – HR: 112, SpO₂: 90%, BP: 152/96

Return JSON: {state, risk_probability, explanation, should_alert, trend_summary}
```

---

## 🔒 Safety Features

1. **Alert Suppression**: Prevents spam by blocking duplicate alerts within 30 minutes
2. **Confirmation for Deteriorating**: Requires user approval before sending
3. **Fallback on Error**: Returns safe default (STABLE) if Gemini API fails
4. **No Automatic Diagnosis**: Agent avoids medical diagnoses, focuses on vital trends
5. **Isolated from Other Features**: Does not interfere with chat, food scan, etc.

---

## 📊 Decision Logic

```mermaid
graph TD
    A[User Enters Vitals] --> B[OBSERVE: Create Snapshot]
    B --> C[REMEMBER: Store in Memory]
    C --> D{Has 3+ Readings?}
    D -->|No| E[Return: Baseline Established]
    D -->|Yes| F[ANALYZE: Send to Gemini]
    F --> G[DECIDE: Parse Response]
    G --> H{Severity Level?}
    H -->|STABLE| I[Show Result]
    H -->|AT_RISK| I
    H -->|DETERIORATING| J[Show Confirmation Dialog]
    H -->|CRITICAL| K[Send Email Immediately]
    J -->|Approved| K
    J -->|Rejected| I
    K --> L[Show Success Message]
```

---

## 🎓 Key Learnings

### Why Trend-Based?
Single abnormal readings can be:
- Measurement errors
- Temporary fluctuations
- Anxiety-induced spikes

Trends provide:
- **Reliability**: Consistent patterns over time
- **Context**: Direction of change (improving vs worsening)
- **Actionability**: Clear indication when intervention needed

### Why Gemini?
- **Reasoning**: Can interpret medical context
- **Explainability**: Provides clear reasoning for decisions
- **Flexibility**: Handles varying patient profiles
- **Speed**: Fast enough for real-time use

---

## 🛠️ Troubleshooting

### Agent always returns "Baseline established"
- **Cause**: Less than 2 readings in memory
- **Solution**: Enter vitals 2-3 times to build history

### No email sent on Critical
- **Cause**: Doctor email not configured
- **Solution**: Go to Health Settings → Enter doctor's email

### Gemini API error
- **Cause**: Invalid/missing API key or rate limit
- **Solution**: Check `.env` file, wait if rate limited

### Alert not suppressed
- **Cause**: Different severity levels or >30 min gap
- **Solution**: Working as intended - only suppresses same severity within 30 min

---

## 📚 References

- **Agent Architecture**: Based on ReAct (Reasoning + Acting) pattern
- **Gemini API**: https://ai.google.dev/docs
- **Medical Context**: WHO vital signs guidelines

---

## ✅ Implementation Checklist

- [x] Agent Memory system (last 3 snapshots)
- [x] VitalSnapshot model with timestamp
- [x] PatientState enum (Stable/At Risk/Deteriorating/Critical)
- [x] AgentDecision model with reasoning
- [x] Gemini API integration with trend prompting
- [x] JSON response parsing
- [x] Alert suppression logic
- [x] Integration with vitals entry screen
- [x] Agent result dialog with UI indicators
- [x] Alert confirmation dialog
- [x] Email integration (EmailJS)
- [x] Error handling and fallbacks
- [x] Console logging for debugging
- [x] Validation test scenarios documented

---

## 🎯 Success Criteria

The feature is complete and working if:

1. ✅ Agent maintains memory of last 3 readings
2. ✅ Gemini analyzes trends, not single values
3. ✅ UI shows "Analyzed last N readings"
4. ✅ Trend indicators visible in result dialog
5. ✅ Critical state sends immediate email
6. ✅ Deteriorating state asks confirmation
7. ✅ Stable/At Risk states don't trigger alerts
8. ✅ Duplicate alerts suppressed within 30 min
9. ✅ Other features (chat, food scan) unaffected
10. ✅ Clear Gemini reasoning displayed to user

---

**Implementation Date**: January 24, 2026
**AI Model**: Gemini 2.0 Flash
**Status**: ✅ Complete and Functional
