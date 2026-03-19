# Quick Reference Guide

## 🚀 Quick Start

```bash
# 1. Clone and setup
git clone https://github.com/Harichandraprasad123456/PatientCareApp.git
cd PatientCareApp
flutter pub get

# 2. Create .env file with your API keys
cp .env.example .env
# Edit .env with your Gemini API key and EmailJS credentials

# 3. Build and install
flutter build apk --debug
adb devices
adb -s YOUR_DEVICE_ID install -r android/app/build/outputs/flutter-apk/app-debug.apk
```

## 📋 Testing AI Agent

### Quick Test Sequence

| Reading | HR | BP | SpO₂ | Temp | Sugar | Expected Result |
|---------|----|----|------|------|-------|-----------------|
| 1 | 72 | 120/80 | 98 | 37.0 | 100 | "1/3 readings collected" |
| 2 | 88 | 138/88 | 94 | 37.8 | 125 | "2/3 readings collected" |
| 3 | 110 | 155/98 | 89 | 38.5 | 155 | **Email sent, memory reset** |

### Agent Memory States

- **1/3**: First reading stored, waiting for more data
- **2/3**: Second reading stored, one more needed for analysis
- **3/3**: Full analysis triggered automatically
- **After Email**: Memory clears back to 1/3 for next cycle

## 🎯 Risk Scoring

### Clinical Thresholds

| Vital | Normal Range | Warning Threshold | Critical Threshold | Points |
|-------|-------------|-------------------|-------------------|--------|
| **SpO₂** | 95-100% | < 95% | < 90% | +1 / +3 |
| **Heart Rate** | 60-100 bpm | 100-110 or 50-60 | > 110 or < 50 | +1 / +2 |
| **Blood Pressure** | < 130/85 | 130-150 or 85-95 | > 150/95 | +1 / +2 |
| **Temperature** | 36.5-37.5°C | 37.5-38.5 or 35.5-36.5 | > 38.5 or < 35.5 | +1 / +2 |
| **Blood Sugar** | 70-140 mg/dL | 140-180 or < 70 | > 180 or < 70 | +1 / +1 |

### Trend Analysis Points

| Trend | Threshold | Points |
|-------|-----------|--------|
| Heart Rate Rising | > 20 bpm | +2 |
| SpO₂ Dropping | > 4% | +3 |
| BP Rising | > 20 mmHg | +2 |
| Temperature Rising | > 1°C | +2 |

### Risk Classification

| Score | State | Action | Color |
|-------|-------|--------|-------|
| 0-1 | **Stable** | Continue monitoring | 🟢 Green |
| 2-3 | **At Risk** | Watch closely | 🟡 Yellow |
| 4-6 | **Deteriorating** | **Email doctor** | 🟠 Orange |
| 7+ | **Critical** | **Immediate alert** | 🔴 Red |

## 📧 Email Alert Format

```
Subject: 🚨 Patient Alert: DETERIORATING - John Doe

Patient Name: John Doe
Patient ID: 12345
Room: 101 | Bed: A

Risk Level: DETERIORATING
Risk Score: 65.0%

Current Vitals:
- Heart Rate: 110 bpm
- Blood Pressure: 155/98 mmHg
- SpO₂: 89%
- Temperature: 38.5°C
- Blood Sugar: 155 mg/dL

Abnormal Vitals:
• Heart Rate: 110 bpm (Normal: 60-100) - ⚠️ Warning
• Blood Pressure: 155/98 mmHg (Normal: <130/85) - 🚨 CRITICAL
• SpO₂: 89% (Normal: 95-100%) - 🚨 CRITICAL
• Temperature: 38.5°C (Normal: 36.5-37.5) - 🚨 CRITICAL

Recorded At: 2026-01-24 10:21:16
```

## 🔧 Common Commands

### Build & Install
```bash
# Debug build
flutter build apk --debug

# Release build
flutter build apk --release

# Install on device
adb -s YOUR_DEVICE_ID install -r android/app/build/outputs/flutter-apk/app-debug.apk

# Run with hot reload
flutter run
```

### Debugging
```bash
# View all logs
adb logcat

# Filter by agent
adb logcat | grep "🤖"

# Filter by email
adb logcat | grep "📧"

# Filter by chat
adb logcat | grep "💬"

# View database
adb shell
cd /data/data/com.example.ai_nutrition/databases
sqlite3 nutrition.db
```

### Device Management
```bash
# List connected devices
adb devices

# Check device info
adb shell getprop ro.product.model

# Uninstall app
adb uninstall com.example.ai_nutrition

# Clear app data
adb shell pm clear com.example.ai_nutrition
```

## 🔑 API Keys Quick Setup

### Gemini AI
1. Visit: https://aistudio.google.com/app/apikey
2. Click "Create API Key"
3. Copy key (starts with `AIza...`)
4. Paste in `.env`: `GEMINI_API_KEY=AIza...`

### EmailJS
1. Visit: https://www.emailjs.com/
2. Sign up / Login
3. Add Gmail service → Note Service ID
4. Create template → Note Template ID
5. Copy Public Key from Account page
6. Paste all in `.env`

## 🐛 Troubleshooting Quick Fixes

| Issue | Quick Fix |
|-------|-----------|
| "Gradle build failed" | APK actually built. Use direct ADB install. |
| "Rate limit exceeded" | Wait 30 seconds. App has cooldown. |
| Email not sending | Check doctor email in Profile tab. |
| Agent not triggering | Need 3 readings. Check doctor email set. |
| Food scan failing | Check camera permissions. |
| Chat not responding | Wait for 30-second cooldown. |

## 📱 Device Requirements

- **OS**: Android 5.0 (API 21) or higher
- **Storage**: 100 MB free space
- **RAM**: 2 GB minimum
- **Camera**: Required for food scanning
- **Internet**: Required for AI features and email alerts

## 🔐 Security Checklist

- [ ] `.env` file created locally
- [ ] `.env` NOT in git repository
- [ ] API keys not hardcoded in source
- [ ] `.gitignore` includes `.env`
- [ ] Only `.env.example` in repository

## 📊 Feature Status

| Feature | Status | Model/Service |
|---------|--------|---------------|
| **AI Risk Triage Agent** | ✅ Working | Rule-based (local) |
| **Food Scanning** | ✅ Working | gemini-2.5-flash |
| **AI Chat** | ✅ Working | gemini-2.5-flash |
| **Email Alerts** | ✅ Working | EmailJS |
| **Vital Monitoring** | ✅ Working | SQLite |
| **Trends/Charts** | ✅ Working | fl_chart |
| **Profile Management** | ✅ Working | SQLite |

## 📞 Support

### Documentation Files
- **README.md** - Complete project documentation
- **SETUP_GUIDE.md** - Detailed setup instructions
- **AI_AGENT_IMPLEMENTATION.md** - Technical architecture
- **CHANGELOG.md** - Version history
- **QUICK_REFERENCE.md** - This file

### Important Notes
1. **Alert Suppression**: 30-minute cooldown prevents spam
2. **Memory Reset**: Automatically resets after email sent
3. **API Limits**: Gemini free tier = 15 requests/min
4. **No Confirmation**: Agent sends email autonomously
5. **Build Workaround**: Use ADB install despite error message

---

**Version**: 1.0.0  
**Last Updated**: January 24, 2026  
**Print this page for quick reference during development!**
