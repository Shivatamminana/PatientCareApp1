# AI Nutrition Coach - Health Monitoring Application

## 📱 Project Overview

AI Nutrition Coach is a comprehensive Flutter-based mobile health monitoring application featuring an **autonomous AI Risk Triage Agent** powered by Gemini AI. The app combines nutrition tracking, food scanning, vital signs monitoring, and intelligent health risk assessment with automated doctor alerts.

## 🎯 Key Features

### 1. **AI Risk Triage Agent (Core Feature)**
- **Autonomous trend-based health monitoring** using rule-based clinical scoring
- **OBSERVE → REMEMBER → ANALYZE → DECIDE → ACT** workflow
- Monitors last 3 vital readings for deterioration patterns
- **Automatic email alerts** to doctors without manual confirmation
- 30-minute alert suppression to prevent spam
- Clinical risk classification:
  - **Stable** (Score 0-1): Normal vitals
  - **At Risk** (Score 2-3): Minor concerns, monitoring
  - **Deteriorating** (Score 4-6): Doctor alert triggered
  - **Critical** (Score 7+): Immediate doctor notification

### 2. **Food Scanning with Gemini Vision AI**
- Camera-based food recognition using **gemini-2.5-flash**
- Automatic nutritional analysis
- Macronutrient breakdown (calories, protein, carbs, fats)
- Food logging with timestamp tracking

### 3. **AI Nutrition Chat**
- Conversational AI assistant using **gemini-2.5-flash**
- Nutrition and health guidance
- 30-second rate limit protection
- Chat history persistence

### 4. **Vital Signs Monitoring**
- Track: Heart Rate, Blood Pressure, SpO₂, Temperature, Blood Sugar
- Real-time trend visualization with charts
- Historical data tracking in SQLite database
- Abnormal vital detection with clinical thresholds

### 5. **Automated Email Alerts (EmailJS)**
- Sends detailed health alerts to configured doctor email
- Includes patient information, vital readings, risk assessment
- **Enhanced alert format** showing exact abnormal values with severity indicators
- Retry logic with timeout handling

### 6. **Patient Profile Management**
- Configure patient details (name, age, room/bed numbers)
- Doctor email configuration
- Health conditions tracking

## 🏗️ Architecture

### AI Risk Triage Agent Flow
```
1. OBSERVE: User enters vitals → Create VitalSnapshot
2. REMEMBER: Store in AgentMemory (maintains last 3 readings)
3. ANALYZE: Rule-based clinical scoring system
   - Check critical thresholds (SpO₂ < 90, HR > 110, etc.)
   - Analyze trends (rising HR, dropping SpO₂, etc.)
   - Calculate deterioration score (0-20 points)
4. DECIDE: Classify risk state based on score
5. ACT: Autonomous action if deteriorating/critical
   - Load patient profile
   - Send email to doctor automatically
   - Show notification to user
   - Reset memory for next cycle
```

### File Structure
```
lib/
├── main.dart                      # Main app, UI, EmailJS service
├── agents/
│   ├── agent_memory.dart         # 3-snapshot memory manager
│   ├── gemini_risk_triage_agent.dart  # Rule-based triage agent
│   └── agent_decision.dart       # Decision model (PatientState enum)
├── models/
│   └── vital_snapshot.dart       # Vital readings data model
└── screens/
    └── triage_agent_screen.dart  # Agent status UI
```

## 🔧 Setup Instructions

### Prerequisites
- **Flutter SDK**: 3.35.3 or higher
- **Dart**: 3.x
- **Android Studio** or **VS Code** with Flutter extensions
- **Android device** or emulator (API 21+)
- **Google Gemini API Key** (free tier: https://aistudio.google.com/app/apikey)
- **EmailJS Account** (free tier: https://www.emailjs.com/)

### Step 1: Clone Repository
```bash
git clone https://github.com/Harichandraprasad123456/PatientCareApp.git
cd PatientCareApp
```

### Step 2: Install Dependencies
```bash
flutter pub get
```

### Step 3: Configure API Keys

Create a `.env` file in the project root:

```env
# Google Gemini AI API Key
GEMINI_API_KEY=your_gemini_api_key_here

# EmailJS Configuration
EMAILJS_SERVICE_ID=your_service_id
EMAILJS_TEMPLATE_ID=your_template_id
EMAILJS_PUBLIC_KEY=your_public_key
```

**Get API Keys:**

1. **Gemini API Key**:
   - Visit: https://aistudio.google.com/app/apikey
   - Click "Create API Key"
   - Copy and paste into `.env`

2. **EmailJS Setup**:
   - Sign up at: https://www.emailjs.com/
   - Create a new service (Gmail recommended)
   - Create email template with these variables:
     ```
     {{patient_name}}, {{patient_id}}, {{room_no}}, {{bed_no}}
     {{heart_rate}}, {{blood_pressure}}, {{spo2}}, {{temperature}}, {{blood_sugar}}
     {{risk_level}}, {{risk_score}}, {{timestamp}}
     {{abnormal_vitals}} (formatted list)
     {{to_email}} (doctor's email)
     ```
   - Copy Service ID, Template ID, and Public Key to `.env`

### Step 4: Build APK

```bash
# Debug build
flutter build apk --debug

# Release build
flutter build apk --release
```

The APK will be generated at:
```
android/app/build/outputs/flutter-apk/app-debug.apk
```

### Step 5: Install on Device

**Via ADB:**
```bash
# List connected devices
adb devices

# Install APK (replace YOUR_DEVICE_ID)
adb -s YOUR_DEVICE_ID install -r android/app/build/outputs/flutter-apk/app-debug.apk
```

**Via Flutter:**
```bash
flutter run
```

## 📊 AI Agent Usage

### Testing the AI Risk Triage Agent

1. **Configure Profile**:
   - Open app → Profile tab
   - Enter patient name, age
   - **Important**: Set doctor's email address
   - Save profile

2. **Test Deteriorating Trend**:
   
   **Reading 1 (Baseline):**
   - Heart Rate: 72
   - Blood Pressure: 120/80
   - Blood Sugar: 100
   - Temperature: 37.0
   - SpO₂: 98
   - Result: "1/3 readings collected"

   **Reading 2 (Slight elevation):**
   - Heart Rate: 88
   - Blood Pressure: 138/88
   - Blood Sugar: 125
   - Temperature: 37.8
   - SpO₂: 94
   - Result: "2/3 readings collected"

   **Reading 3 (Deteriorating):**
   - Heart Rate: 110
   - Blood Pressure: 155/98
   - Blood Sugar: 155
   - Temperature: 38.5
   - SpO₂: 89
   - **Expected**: Automatic email sent to doctor, memory resets to 1/3

3. **View Agent Status**:
   - Tap brain icon (🧠) on Home screen
   - View memory snapshot count (X/3)
   - See latest vitals and trends

## 🧪 Clinical Scoring System

### Point Values
- **SpO₂ < 90%**: +3 points (Critical)
- **Heart Rate > 110 or < 50**: +2 points
- **Blood Pressure > 150/95**: +2 points
- **Temperature > 38.5°C or < 35.5°C**: +2 points
- **Blood Sugar > 180 or < 70**: +1 point
- **HR rising > 20 bpm**: +2 points
- **SpO₂ dropping > 4%**: +3 points
- **BP rising > 20 mmHg**: +2 points
- **Temperature rising > 1°C**: +2 points

### Risk Classification
| Score | State | Action |
|-------|-------|--------|
| 0-1 | Stable | No alert |
| 2-3 | At Risk | Monitoring only |
| 4-6 | Deteriorating | **Email sent to doctor** |
| 7+ | Critical | **Immediate email alert** |

## 🔌 Technologies Used

- **Flutter/Dart**: Cross-platform mobile framework
- **Google Gemini AI**: 
  - `gemini-2.5-flash` for food scanning and chat
  - Rule-based system for vital triage (no API dependency)
- **EmailJS**: REST API for automated doctor alerts
- **SQLite**: Local database for vitals, profiles, risk assessments
- **flutter_dotenv**: Secure environment variable management
- **http**: REST API client
- **fl_chart**: Data visualization
- **image_picker**: Camera integration
- **shared_preferences**: Settings persistence

## 📧 Email Alert Format

Doctor receives detailed alerts with:
```
Patient Alert: Abnormal Vital Detected

Patient Name: John Doe
Patient ID: 123
Room: 101 | Bed: 5

Risk Level: Deteriorating
Risk Score: 65.0%

Current Vitals:
- Heart Rate: 110 bpm
- Blood Pressure: 155/98 mmHg
- SpO₂: 89%
- Temperature: 38.5°C
- Blood Sugar: 155 mg/dL

Abnormal Vitals:
• Heart Rate: 110 bpm (Normal: 60-100) - ⚠️ Warning
• Blood Pressure: 155/98 mmHg (Normal: <130/85) - ⚠️ Critical
• SpO₂: 89% (Normal: 95-100%) - 🚨 CRITICAL
• Temperature: 38.5°C (Normal: 36.5-37.5) - ⚠️ Critical

Recorded At: 2026-01-24 10:21:16

This alert was generated by an AI-assisted health monitoring system.
```

## 🐛 Known Issues & Solutions

### Issue: "Gradle build failed to produce .apk file"
- **Cause**: Flutter path detection bug
- **Solution**: APK actually builds successfully
- **Workaround**: Use direct ADB install command (see Step 5)

### Issue: Chat "Rate Limit Exceeded"
- **Cause**: Gemini free tier limits (15 requests/min)
- **Solution**: App has 30-second cooldown between messages
- **Note**: Food scan and chat share same quota on `gemini-2.5-flash`

### Issue: Email not sending
- **Check**: Doctor email configured in Profile tab
- **Check**: EmailJS credentials correct in `.env`
- **Check**: Internet connection active
- **Check**: Logs show "🤖 📧 Email sent successfully"

## 🤝 Contributing

This project was developed as part of a health monitoring system assignment. For improvements:
1. Fork the repository
2. Create feature branch (`git checkout -b feature/YourFeature`)
3. Commit changes (`git commit -m 'Add YourFeature'`)
4. Push to branch (`git push origin feature/YourFeature`)
5. Open Pull Request

## 📄 License

This project is licensed under the MIT License.

## 👨‍💻 Developer

**Harichandraprasad**
- GitHub: [@Harichandraprasad123456](https://github.com/Harichandraprasad123456)
- Project Repository: [PatientCareApp](https://github.com/Harichandraprasad123456/PatientCareApp)

## 🙏 Acknowledgments

- Google Gemini AI for providing free API access
- EmailJS for reliable email delivery service
- Flutter team for excellent framework documentation
- Clinical threshold values based on standard medical guidelines

---

**Version**: 1.0.0  
**Last Updated**: January 24, 2026  
**Status**: Production Ready ✅

