# Changelog

All notable changes to the AI Nutrition Coach project will be documented in this file.

## [1.0.0] - 2026-01-24

### Added

#### Core Features
- **AI Risk Triage Agent** with autonomous trend-based health monitoring
  - OBSERVE → REMEMBER → ANALYZE → DECIDE → ACT workflow
  - Rule-based clinical scoring system (0-20 points)
  - 4-tier risk classification: Stable, At Risk, Deteriorating, Critical
  - 3-snapshot memory system for trend analysis
  - Automatic memory reset after alert sent
  - 30-minute alert suppression to prevent spam
  
- **Automated Email Alerts** using EmailJS
  - Autonomous doctor notifications (no manual confirmation)
  - Detailed abnormal vitals formatting with severity indicators
  - Shows exact values, normal ranges, and severity levels
  - Format: "• Vital: Value (Normal: Range) - ⚠️/🚨 Severity"
  - Retry logic with 3 attempts and 2-second delays
  
- **Food Scanning** with Gemini Vision AI
  - Camera-based food recognition using gemini-2.5-flash model
  - Automatic nutritional analysis
  - Macronutrient breakdown display
  - Food logging with timestamp tracking
  
- **AI Nutrition Chat**
  - Conversational AI assistant using gemini-2.5-flash
  - Nutrition and health guidance
  - 30-second rate limit protection
  - Chat history persistence with SQLite
  
- **Vital Signs Monitoring**
  - Track Heart Rate, Blood Pressure, SpO₂, Temperature, Blood Sugar
  - Real-time trend visualization with fl_chart
  - Historical data tracking in SQLite database
  - Abnormal vital detection with clinical thresholds
  
- **Patient Profile Management**
  - Configure patient details (name, age, room/bed numbers)
  - Doctor email configuration
  - Health conditions tracking
  - Profile persistence across sessions

#### Technical Implementation
- SQLite database schema for vitals, profiles, risk assessments
- Environment variable management with flutter_dotenv
- Secure API key handling (.env file)
- Background agent evaluation on vital entry
- Comprehensive error handling and logging
- Debug logging with emoji prefixes (💬, 🤖, 📧)

### Fixed
- RangeError when accessing history with < 3 readings
  - Added check: require exactly 3 readings before analysis
- Memory not resetting after email sent
  - Added `GeminiRiskTriageAgent.clearMemory()` after successful alert
- Chat rate limit errors
  - Switched from gemini-2.0-flash to gemini-2.5-flash
  - Shares quota with food scan feature
- Build path detection issue
  - Documented workaround: use direct ADB install command
- Email lacking detailed vital information
  - Enhanced with auto-detection of abnormal vitals
  - Added severity indicators and normal ranges

### Changed
- Gemini model endpoints:
  - Chat: gemini-2.0-flash → gemini-2.5-flash
  - Food scan: gemini-2.5-flash (unchanged)
  - Vital triage: Rule-based system (no API dependency)
- Chat cooldown: 15 seconds → 30 seconds
- Email format: Added detailed abnormal vitals section with formatting
- Logging: print() → debugPrint() for better visibility

### Technical Details
- Flutter SDK: 3.35.3
- Dart SDK: 3.x
- Target Platform: Android 15 (API 35)
- Minimum SDK: Android 5.0 (API 21)
- Dependencies:
  - google_generative_ai: ^0.4.6
  - sqflite: Latest
  - flutter_dotenv: Latest
  - http: Latest
  - fl_chart: Latest
  - image_picker: Latest
  - shared_preferences: Latest

### Security
- .gitignore configured to exclude .env file
- API keys never hardcoded in source
- EmailJS credentials secured via environment variables
- Example .env template provided in documentation

### Known Issues
- Flutter build reports "failed to produce .apk" but APK builds successfully
  - Workaround: Use direct ADB install command
- Gemini API free tier limitations (15 requests/min)
  - Mitigation: 30-second cooldown implemented

### Documentation
- Comprehensive README.md with setup instructions
- Clinical scoring system explained
- Email alert format documented
- Troubleshooting guide included
- API key configuration steps detailed

---

## Version History

- **v1.0.0** (2026-01-24): Initial production release with full AI agent implementation
