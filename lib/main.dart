import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:image_picker/image_picker.dart';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'dart:convert';
import 'dart:async';
import 'dart:math';
import 'dart:typed_data';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart' as path_package;
import 'package:intl/intl.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:timezone/data/latest.dart' as tz_data;
import 'screens/triage_agent_screen.dart';
import 'models/vital_snapshot.dart';
import 'agents/gemini_risk_triage_agent.dart';
import 'agents/agent_decision.dart';
import 'agents/agent_memory.dart';

// --- EMAIL ALERT SERVICE ---
class EmailAlertService {
  // EmailJS Configuration - Load from environment variables
  static String? _serviceId;
  static String? _templateId;
  static String? _publicKey;
  static bool _initialized = false;
  static String? _lastError;

  // Initialize EmailJS credentials from environment variables
  static void initialize() {
    try {
      _serviceId = dotenv.env['EMAILJS_SERVICE_ID'];
      _templateId = dotenv.env['EMAILJS_TEMPLATE_ID'];
      _publicKey = dotenv.env['EMAILJS_PUBLIC_KEY'];

      // Fallback to hardcoded values if .env not configured (development mode)
      _serviceId ??= 'service_7ga3rdd';
      _templateId ??= 'template_s4my10t';
      _publicKey ??= '54L7U6pzqsNOgh69v';

      _initialized = true;
      print('✅ EmailJS initialized successfully');
      print('   Service ID: ${_serviceId?.substring(0, 10)}...');
      print('   Template ID: ${_templateId?.substring(0, 12)}...');
      print('   Public Key: ${_publicKey?.substring(0, 8)}...');
    } catch (e) {
      _initialized = false;
      _lastError = 'Failed to initialize EmailJS: $e';
      print('❌ $_lastError');
    }
  }

  // Validate credentials before sending
  static bool _validateCredentials() {
    if (!_initialized) {
      _lastError = 'EmailJS not initialized. Call initialize() first.';
      return false;
    }

    if (_serviceId == null || _serviceId!.isEmpty) {
      _lastError = 'EmailJS SERVICE_ID is missing or empty';
      return false;
    }

    if (_templateId == null || _templateId!.isEmpty) {
      _lastError = 'EmailJS TEMPLATE_ID is missing or empty';
      return false;
    }

    if (_publicKey == null || _publicKey!.isEmpty) {
      _lastError = 'EmailJS PUBLIC_KEY is missing or empty';
      return false;
    }

    return true;
  }

  // Get last error message for debugging
  static String? getLastError() => _lastError;

  static Future<EmailSendResult> sendDoctorAlert({
    required PatientProfile patientProfile,
    required VitalReading vitals,
    required RiskAssessment riskAssessment,
    required List<VitalStatus> abnormalVitals,
  }) async {
    try {
      _lastError = null;

      print('🔍 Starting email send process...');

      // Validate credentials
      if (!_validateCredentials()) {
        print('❌ EmailJS validation failed: $_lastError');
        return EmailSendResult(
          success: false,
          errorMessage: _lastError ?? 'Configuration error',
          errorType: EmailErrorType.configurationError,
        );
      }

      // Validate doctor email
      if (patientProfile.doctorEmail == null ||
          patientProfile.doctorEmail!.isEmpty) {
        _lastError = 'Doctor email is empty or not configured';
        print('❌ $_lastError');
        return EmailSendResult(
          success: false,
          errorMessage: _lastError!,
          errorType: EmailErrorType.invalidEmail,
        );
      }

      // Validate email format
      final emailRegex = RegExp(r'^[\w-\.]+@([\w-]+\.)+[\w-]{2,4}$');
      if (!emailRegex.hasMatch(patientProfile.doctorEmail!)) {
        _lastError = 'Invalid email format: ${patientProfile.doctorEmail}';
        print('❌ $_lastError');
        return EmailSendResult(
          success: false,
          errorMessage: 'Invalid doctor email format',
          errorType: EmailErrorType.invalidEmail,
        );
      }

      print('📧 Preparing to send email to: ${patientProfile.doctorEmail}');

      // Build detailed abnormal vitals section
      String abnormalVitalsDetails = '';
      if (abnormalVitals.isNotEmpty) {
        abnormalVitalsDetails = abnormalVitals
            .where((v) => v.status != 'Normal')
            .map((v) =>
                '• ${v.name}: ${v.userValue} (Normal: ${v.normalRange}) - ⚠️ ${v.status}')
            .join('\n');
      }

      // If no abnormal vitals provided, build from current readings
      if (abnormalVitalsDetails.isEmpty) {
        List<String> concerningVitals = [];

        // Check each vital against thresholds
        if (vitals.heartRate != null) {
          if (vitals.heartRate! > 100 || vitals.heartRate! < 60) {
            concerningVitals.add(
                '• Heart Rate: ${vitals.heartRate!.toInt()} bpm (Normal: 60-100) - ${vitals.heartRate! > 110 ? "⚠️ Critical" : "⚠️ Warning"}');
          }
        }

        if (vitals.systolicBP != null && vitals.diastolicBP != null) {
          if (vitals.systolicBP! > 140 || vitals.diastolicBP! > 90) {
            concerningVitals.add(
                '• Blood Pressure: ${vitals.systolicBP!.toInt()}/${vitals.diastolicBP!.toInt()} mmHg (Normal: <130/85) - ${vitals.systolicBP! > 150 ? "⚠️ Critical" : "⚠️ Warning"}');
          }
        }

        if (vitals.spo2 != null) {
          if (vitals.spo2! < 95) {
            concerningVitals.add(
                '• SpO₂: ${vitals.spo2!.toInt()}% (Normal: 95-100%) - ${vitals.spo2! < 90 ? "🚨 CRITICAL" : "⚠️ Warning"}');
          }
        }

        if (vitals.temperature != null) {
          if (vitals.temperature! > 37.5 || vitals.temperature! < 36.0) {
            concerningVitals.add(
                '• Temperature: ${vitals.temperature!.toStringAsFixed(1)}°C (Normal: 36.5-37.5) - ${vitals.temperature! > 38.5 ? "⚠️ Critical" : "⚠️ Warning"}');
          }
        }

        if (vitals.bloodSugar != null) {
          if (vitals.bloodSugar! > 140 || vitals.bloodSugar! < 70) {
            concerningVitals.add(
                '• Blood Sugar: ${vitals.bloodSugar!.toInt()} mg/dL (Normal: 80-120) - ${vitals.bloodSugar! > 180 || vitals.bloodSugar! < 70 ? "⚠️ Critical" : "⚠️ Warning"}');
          }
        }

        abnormalVitalsDetails = concerningVitals.isNotEmpty
            ? concerningVitals.join('\n')
            : 'Multiple vitals showing concerning trends';
      }

      // Prepare email template parameters
      final templateParams = {
        'to_email': patientProfile.doctorEmail!,
        'email': patientProfile
            .doctorEmail!, // Required for Reply To field in template
        'patient_name': patientProfile.patientName,
        'patient_id': patientProfile.patientId,
        'room_no': patientProfile.roomNumber ?? 'N/A',
        'bed_no': patientProfile.bedNumber ?? 'N/A',
        'heart_rate': vitals.heartRate?.toInt().toString() ?? 'N/A',
        'blood_pressure':
            vitals.systolicBP != null && vitals.diastolicBP != null
                ? '${vitals.systolicBP!.toInt()}/${vitals.diastolicBP!.toInt()}'
                : 'N/A',
        'blood_sugar': vitals.bloodSugar?.toInt().toString() ?? 'N/A',
        'temperature': vitals.temperature?.toStringAsFixed(1) ?? 'N/A',
        'spo2': vitals.spo2?.toInt().toString() ?? 'N/A',
        'risk_level': riskAssessment.severityLevel,
        'risk_score': riskAssessment.riskScore.toStringAsFixed(1),
        'timestamp': DateFormat('yyyy-MM-dd HH:mm:ss').format(DateTime.now()),
        'abnormal_vitals': abnormalVitalsDetails,
      };

      print('📤 Sending email via EmailJS REST API...');

      // Retry logic for better reliability
      int maxRetries = 3;
      int retryDelay = 2; // seconds

      for (int attempt = 1; attempt <= maxRetries; attempt++) {
        try {
          print('   Attempt $attempt of $maxRetries...');

          final response = await http
              .post(
                Uri.parse('https://api.emailjs.com/api/v1.0/email/send'),
                headers: {
                  'Content-Type': 'application/json; charset=utf-8',
                  'User-Agent':
                      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
                  'Accept': 'application/json, text/plain, */*',
                  'Accept-Language': 'en-US,en;q=0.9',
                  'Origin': 'https://dashboard.emailjs.com',
                  'Referer': 'https://dashboard.emailjs.com/',
                  'Sec-Fetch-Dest': 'empty',
                  'Sec-Fetch-Mode': 'cors',
                  'Sec-Fetch-Site': 'same-site',
                },
                body: json.encode({
                  'service_id': _serviceId,
                  'template_id': _templateId,
                  'user_id': _publicKey,
                  'template_params': templateParams,
                }),
              )
              .timeout(const Duration(seconds: 30));

          print('📥 Response Status: ${response.statusCode}');

          // Check status code FIRST before trying to parse body
          if (response.statusCode == 200) {
            print('✅ Email sent successfully on attempt $attempt!');
            // Don't try to parse response body, just return success
            return EmailSendResult(
              success: true,
              errorMessage: null,
              errorType: null,
            );
          }

          // Only parse body for error responses
          print('📥 Response Body: ${response.body}');

          if (response.statusCode == 400) {
            // Bad request - likely configuration error, don't retry
            String errorDetail = response.body;
            try {
              final errorBody = json.decode(response.body);
              errorDetail = errorBody['message'] ?? errorBody.toString();
            } catch (e) {
              // Response body is plain text
            }

            _lastError = 'EmailJS Error: $errorDetail';

            // Provide specific error messages
            if (errorDetail.contains('service ID not found') ||
                errorDetail.contains('Service ID')) {
              _lastError = _lastError! +
                  '\n\n⚠️ ACTION REQUIRED:\n1. Go to https://dashboard.emailjs.com/admin\n2. Create or verify your Email Service\n3. Copy the correct SERVICE_ID\n4. Update .env file: EMAILJS_SERVICE_ID=your_actual_service_id';
            } else if (errorDetail.contains('template') ||
                errorDetail.contains('Template')) {
              _lastError = _lastError! +
                  '\n\n⚠️ ACTION REQUIRED:\n1. Go to https://dashboard.emailjs.com/admin/templates\n2. Create or verify your Email Template\n3. Copy the TEMPLATE_ID (not the name!)\n4. Update .env file: EMAILJS_TEMPLATE_ID=your_actual_template_id';
            } else if (errorDetail.contains('public key') ||
                errorDetail.contains('user_id')) {
              _lastError = _lastError! +
                  '\n\n⚠️ ACTION REQUIRED:\n1. Go to https://dashboard.emailjs.com/admin/account\n2. Copy your Public Key\n3. Update .env file: EMAILJS_PUBLIC_KEY=your_actual_public_key';
            }

            print('❌ $_lastError');
            return EmailSendResult(
              success: false,
              errorMessage: _lastError!,
              errorType: EmailErrorType.configurationError,
            );
          } else if (response.statusCode == 403) {
            // Forbidden - API calls disabled or blocked
            _lastError =
                'EmailJS API access denied (403 Forbidden)\n\n⚠️ POSSIBLE CAUSES:\n1. EmailJS account not verified\n2. API access disabled for your account\n3. Service not properly configured\n4. Free tier limit exceeded\n\nVisit https://dashboard.emailjs.com to check your account status.';
            print('❌ $_lastError');
            return EmailSendResult(
              success: false,
              errorMessage: _lastError!,
              errorType: EmailErrorType.configurationError,
            );
          } else if (response.statusCode == 429) {
            // Rate limit exceeded
            _lastError = 'EmailJS quota exhausted (200 emails/month limit)';
            print('❌ $_lastError');
            return EmailSendResult(
              success: false,
              errorMessage: _lastError!,
              errorType: EmailErrorType.quotaExceeded,
            );
          } else if (attempt < maxRetries) {
            // Retry for other errors
            print(
                '⚠️ Attempt $attempt failed. Retrying in $retryDelay seconds...');
            await Future.delayed(Duration(seconds: retryDelay));
            retryDelay *= 2; // Exponential backoff
          } else {
            // Final attempt failed
            _lastError = 'Email send failed: HTTP ${response.statusCode}';
            print('❌ $_lastError');
            return EmailSendResult(
              success: false,
              errorMessage: _lastError!,
              errorType: EmailErrorType.networkError,
            );
          }
        } on TimeoutException {
          if (attempt < maxRetries) {
            print('⚠️ Request timeout. Retrying...');
            await Future.delayed(Duration(seconds: retryDelay));
            retryDelay *= 2;
          } else {
            _lastError = 'Request timeout after $maxRetries attempts';
            print('❌ $_lastError');
            return EmailSendResult(
              success: false,
              errorMessage: _lastError!,
              errorType: EmailErrorType.timeout,
            );
          }
        } catch (e) {
          String errorDetail = e.toString();

          print('🔍 RAW ERROR: $e');
          print('🔍 ERROR TYPE: ${e.runtimeType}');

          // Keep original error for now, don't mask it
          String userMessage =
              'Network error while sending email:\n\n$errorDetail\n\n';

          // Provide specific network error guidance only if we're sure
          if (errorDetail.contains('SocketException')) {
            userMessage += '💡 This is a network connectivity issue.\n' +
                'Try:\n' +
                '1. Check WiFi/Mobile data is ON\n' +
                '2. Try opening a website in Chrome\n' +
                '3. Disable VPN if active\n' +
                '4. Check app permissions in Settings';
          } else if (errorDetail.contains('HandshakeException') ||
              errorDetail.contains('CERTIFICATE')) {
            userMessage += '💡 SSL Certificate issue.\n' +
                'Check:\n' +
                '1. Device date/time is correct\n' +
                '2. Android OS is updated';
          } else if (errorDetail.contains('TimeoutException')) {
            userMessage +=
                '💡 Request timed out.\n' + 'Server took too long to respond.';
          }

          if (attempt < maxRetries) {
            print('⚠️ Attempt $attempt failed: $errorDetail');
            print('   Retrying in $retryDelay seconds...');
            await Future.delayed(Duration(seconds: retryDelay));
            retryDelay *= 2;
          } else {
            _lastError = userMessage;
            print('❌ $_lastError');
            return EmailSendResult(
              success: false,
              errorMessage: _lastError!,
              errorType: EmailErrorType.networkError,
            );
          }
        }
      }

      // Should not reach here, but just in case
      return EmailSendResult(
        success: false,
        errorMessage: 'Unknown error occurred',
        errorType: EmailErrorType.unknownError,
      );
    } catch (e) {
      _lastError = 'Unexpected error: $e';
      print('❌ $_lastError');
      return EmailSendResult(
        success: false,
        errorMessage: _lastError!,
        errorType: EmailErrorType.unknownError,
      );
    }
  }
}

// Email send result class for better error handling
class EmailSendResult {
  final bool success;
  final String? errorMessage;
  final EmailErrorType? errorType;

  EmailSendResult({
    required this.success,
    this.errorMessage,
    this.errorType,
  });

  String getUserFriendlyMessage() {
    if (success) return 'Email sent successfully';

    switch (errorType) {
      case EmailErrorType.configurationError:
        return 'Email configuration error. Please contact support.';
      case EmailErrorType.invalidEmail:
        return 'Invalid email address. Please update doctor email.';
      case EmailErrorType.quotaExceeded:
        return 'Email service limit reached. Please try again later.';
      case EmailErrorType.timeout:
        return 'Email request timeout. Please check your internet connection.';
      case EmailErrorType.networkError:
        return 'Network error. Please check your internet connection.';
      default:
        return errorMessage ?? 'Failed to send email. Please try again.';
    }
  }
}

// Error types for better categorization
enum EmailErrorType {
  configurationError,
  invalidEmail,
  quotaExceeded,
  timeout,
  networkError,
  unknownError,
}

// --- LEVEL 5: UNIFIED DESIGN SYSTEM ---
class AppColors {
  // Primary Brand Colors
  static const primaryGreen = Color(0xFF00897B);
  static const primaryTeal = Color(0xFF4ECDC4);
  static const darkGreen = Color(0xFF00695C);
  static const lightGreen = Color(0xFF4DB6AC);

  // UI Colors
  static const backgroundLight = Color(0xFFF8FAFB);
  static const backgroundDark = Color(0xFF121212);
  static const cardLight = Colors.white;
  static const cardDark = Color(0xFF1E1E1E);

  // Text Colors
  static const textPrimary = Color(0xFF1A1A1A);
  static const textSecondary = Color(0xFF6B6B6B);
  static const textTertiary = Color(0xFF9E9E9E);

  // Status Colors
  static const success = Color(0xFF4CAF50);
  static const warning = Color(0xFFFF9800);
  static const error = Color(0xFFE53935);
  static const info = Color(0xFF2196F3);

  // Gradient Sets
  static const greenGradient = [Color(0xFF00897B), Color(0xFF4DB6AC)];
  static const tealGradient = [Color(0xFF4ECDC4), Color(0xFF44A08D)];
  static const blueGradient = [Color(0xFF667EEA), Color(0xFF764BA2)];
  static const orangeGradient = [Color(0xFFFFB75E), Color(0xFFED8F03)];
}

class AppTextStyles {
  // Headings
  static const h1 = TextStyle(
      fontSize: 32, fontWeight: FontWeight.bold, color: AppColors.textPrimary);
  static const h2 = TextStyle(
      fontSize: 24, fontWeight: FontWeight.bold, color: AppColors.textPrimary);
  static const h3 = TextStyle(
      fontSize: 20, fontWeight: FontWeight.w600, color: AppColors.textPrimary);
  static const h4 = TextStyle(
      fontSize: 18, fontWeight: FontWeight.w600, color: AppColors.textPrimary);

  // Body Text
  static const bodyLarge =
      TextStyle(fontSize: 16, color: AppColors.textPrimary, height: 1.5);
  static const bodyMedium =
      TextStyle(fontSize: 14, color: AppColors.textPrimary, height: 1.5);
  static const bodySmall =
      TextStyle(fontSize: 12, color: AppColors.textSecondary, height: 1.4);

  // Special
  static const caption = TextStyle(fontSize: 12, color: AppColors.textTertiary);
  static const button =
      TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: Colors.white);
}

class AppSpacing {
  static const xs = 4.0;
  static const sm = 8.0;
  static const md = 12.0;
  static const lg = 16.0;
  static const xl = 24.0;
  static const xxl = 32.0;
  static const xxxl = 40.0;
}

class AppRadius {
  static const sm = 8.0;
  static const md = 12.0;
  static const lg = 16.0;
  static const xl = 20.0;
  static const round = 100.0;
}

// --- Global Variables ---
String geminiApiKey = '';
String ollamaBaseUrl = 'http://192.168.74.1:11434';

enum AiProvider { gemini, ollama }

// Level 4: Theme Mode
enum AppThemeMode { light, dark, system }

// --- User Profile Data Class ---
class UserProfile {
  final String name;
  final String goal;
  final List<String> healthConditions;
  final List<String> dietaryPreferences;

  UserProfile({
    this.name = 'User',
    this.goal = 'Maintain health',
    this.healthConditions = const [],
    this.dietaryPreferences = const [],
  });
}

// Level 4: Mood Entry
class MoodEntry {
  final int? id;
  final String mood; // Happy, Neutral, Stressed, Tired, Energetic
  final String date;
  final String timestamp;

  MoodEntry({
    this.id,
    required this.mood,
    required this.date,
    required this.timestamp,
  });

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'mood': mood,
      'date': date,
      'timestamp': timestamp,
    };
  }
}

// --- HEALTH MONITORING DATA MODELS ---

class VitalReading {
  final int? id;
  final String userId;
  final String timestamp;
  final int? heartRate; // bpm
  final int? systolicBP; // mmHg
  final int? diastolicBP; // mmHg
  final double? bloodSugar; // mg/dL
  final double? temperature; // °C
  final int? spo2; // %

  VitalReading({
    this.id,
    required this.userId,
    required this.timestamp,
    this.heartRate,
    this.systolicBP,
    this.diastolicBP,
    this.bloodSugar,
    this.temperature,
    this.spo2,
  });

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'user_id': userId,
      'timestamp': timestamp,
      'heart_rate': heartRate,
      'systolic_bp': systolicBP,
      'diastolic_bp': diastolicBP,
      'blood_sugar': bloodSugar,
      'temperature': temperature,
      'spo2': spo2,
    };
  }

  factory VitalReading.fromMap(Map<String, dynamic> map) {
    return VitalReading(
      id: map['id'] as int?,
      userId: map['user_id'] as String,
      timestamp: map['timestamp'] as String,
      heartRate: map['heart_rate'] as int?,
      systolicBP: map['systolic_bp'] as int?,
      diastolicBP: map['diastolic_bp'] as int?,
      bloodSugar: map['blood_sugar'] != null
          ? (map['blood_sugar'] as num).toDouble()
          : null,
      temperature: map['temperature'] != null
          ? (map['temperature'] as num).toDouble()
          : null,
      spo2: map['spo2'] as int?,
    );
  }
}

class RiskAssessment {
  final int? id;
  final String userId;
  final String timestamp;
  final double riskScore; // 0-100
  final String severityLevel; // Low, Medium, High, Critical
  final List<String> detectedRisks;
  final String? aiExplanation;

  RiskAssessment({
    this.id,
    required this.userId,
    required this.timestamp,
    required this.riskScore,
    required this.severityLevel,
    required this.detectedRisks,
    this.aiExplanation,
  });

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'user_id': userId,
      'timestamp': timestamp,
      'risk_score': riskScore,
      'severity_level': severityLevel,
      'detected_risks': detectedRisks.join('|'),
      'ai_explanation': aiExplanation,
    };
  }

  factory RiskAssessment.fromMap(Map<String, dynamic> map) {
    return RiskAssessment(
      id: map['id'] as int?,
      userId: map['user_id'] as String,
      timestamp: map['timestamp'] as String,
      riskScore: (map['risk_score'] as num).toDouble(),
      severityLevel: map['severity_level'] as String,
      detectedRisks: (map['detected_risks'] as String)
          .split('|')
          .where((s) => s.isNotEmpty)
          .toList(),
      aiExplanation: map['ai_explanation'] as String?,
    );
  }
}

// --- VITAL STATUS FOR DETAILED BREAKDOWN ---
class VitalStatus {
  final String name;
  final String? userValue;
  final String normalRange;
  final String status; // 'Normal', 'Warning', 'Critical'
  final String explanation;
  final Color statusColor;

  VitalStatus({
    required this.name,
    this.userValue,
    required this.normalRange,
    required this.status,
    required this.explanation,
    required this.statusColor,
  });
}

// --- PATIENT PROFILE DATA MODEL ---
class PatientProfile {
  final int? id;
  final String patientName;
  final String patientId;
  final String? roomNumber;
  final String? bedNumber;
  final String? doctorEmail;
  final String timestamp;

  PatientProfile({
    this.id,
    required this.patientName,
    required this.patientId,
    this.roomNumber,
    this.bedNumber,
    this.doctorEmail,
    required this.timestamp,
  });

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'patient_name': patientName,
      'patient_id': patientId,
      'room_number': roomNumber,
      'bed_number': bedNumber,
      'doctor_email': doctorEmail,
      'timestamp': timestamp,
    };
  }

  factory PatientProfile.fromMap(Map<String, dynamic> map) {
    return PatientProfile(
      id: map['id'] as int?,
      patientName: map['patient_name'] as String,
      patientId: map['patient_id'] as String,
      roomNumber: map['room_number'] as String?,
      bedNumber: map['bed_number'] as String?,
      doctorEmail: map['doctor_email'] as String?,
      timestamp: map['timestamp'] as String,
    );
  }
}

class HealthAlert {
  final int? id;
  final String userId;
  final String timestamp;
  final String alertType;
  final String severity;
  final String message;
  final bool isRead;
  final String? lastShownTime;

  HealthAlert({
    this.id,
    required this.userId,
    required this.timestamp,
    required this.alertType,
    required this.severity,
    required this.message,
    this.isRead = false,
    this.lastShownTime,
  });

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'user_id': userId,
      'timestamp': timestamp,
      'alert_type': alertType,
      'severity': severity,
      'message': message,
      'is_read': isRead ? 1 : 0,
      'last_shown_time': lastShownTime,
    };
  }

  factory HealthAlert.fromMap(Map<String, dynamic> map) {
    return HealthAlert(
      id: map['id'] as int?,
      userId: map['user_id'] as String,
      timestamp: map['timestamp'] as String,
      alertType: map['alert_type'] as String,
      severity: map['severity'] as String,
      message: map['message'] as String,
      isRead: (map['is_read'] as int) == 1,
      lastShownTime: map['last_shown_time'] as String?,
    );
  }
}

// Level 6: Meal Plan Data Models
class MealPlanItem {
  final String mealType; // Breakfast, Lunch, Dinner, Snack
  final List<String> items;
  final double calories;

  MealPlanItem({
    required this.mealType,
    required this.items,
    required this.calories,
  });

  Map<String, dynamic> toMap() {
    return {
      'meal_type': mealType,
      'items': items.join('|'), // Store as pipe-separated string
      'calories': calories,
    };
  }

  factory MealPlanItem.fromMap(Map<String, dynamic> map) {
    return MealPlanItem(
      mealType: map['meal_type'] as String,
      items: (map['items'] as String).split('|'),
      calories: map['calories'] as double,
    );
  }
}

class MealPlanDay {
  final String dayName;
  final List<MealPlanItem> meals;
  final double totalCalories;
  final String createdAt;

  MealPlanDay({
    required this.dayName,
    required this.meals,
    required this.totalCalories,
    required this.createdAt,
  });

  Map<String, dynamic> toMap() {
    return {
      'day_name': dayName,
      'total_calories': totalCalories,
      'created_at': createdAt,
    };
  }
}

class WeeklyMealPlan {
  final List<MealPlanDay> days;

  WeeklyMealPlan({required this.days});
}

// Level 7: Weight Tracking Data Model
class WeightEntry {
  final int? id;
  final double weight;
  final String date;
  final double? bmi; // Optional BMI

  WeightEntry({
    this.id,
    required this.weight,
    required this.date,
    this.bmi,
  });

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'weight': weight,
      'date': date,
      'bmi': bmi,
    };
  }

  factory WeightEntry.fromMap(Map<String, dynamic> map) {
    return WeightEntry(
      id: map['id'] as int?,
      weight: map['weight'] as double,
      date: map['date'] as String,
      bmi: map['bmi'] as double?,
    );
  }
}

// Level 7: Notification Settings Data Model
class NotificationSettings {
  final int? id;
  final bool waterReminder;
  final int waterInterval; // in hours
  final bool mealReminder;
  final String mealTimes; // JSON string of times
  final bool sleepReminder;
  final String sleepTime;

  NotificationSettings({
    this.id,
    required this.waterReminder,
    required this.waterInterval,
    required this.mealReminder,
    required this.mealTimes,
    required this.sleepReminder,
    required this.sleepTime,
  });

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'water_reminder': waterReminder ? 1 : 0,
      'water_interval': waterInterval,
      'meal_reminder': mealReminder ? 1 : 0,
      'meal_times': mealTimes,
      'sleep_reminder': sleepReminder ? 1 : 0,
      'sleep_time': sleepTime,
    };
  }

  factory NotificationSettings.fromMap(Map<String, dynamic> map) {
    return NotificationSettings(
      id: map['id'] as int?,
      waterReminder: map['water_reminder'] == 1,
      waterInterval: map['water_interval'] as int,
      mealReminder: map['meal_reminder'] == 1,
      mealTimes: map['meal_times'] as String,
      sleepReminder: map['sleep_reminder'] == 1,
      sleepTime: map['sleep_time'] as String,
    );
  }
}

// Level 7: Streak Data Model
class StreakData {
  final int? id;
  final String streakType; // 'meal', 'water', 'mood'
  final int streakCount;
  final String lastActionDate;

  StreakData({
    this.id,
    required this.streakType,
    required this.streakCount,
    required this.lastActionDate,
  });

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'streak_type': streakType,
      'streak_count': streakCount,
      'last_action_date': lastActionDate,
    };
  }

  factory StreakData.fromMap(Map<String, dynamic> map) {
    return StreakData(
      id: map['id'] as int?,
      streakType: map['streak_type'] as String,
      streakCount: map['streak_count'] as int,
      lastActionDate: map['last_action_date'] as String,
    );
  }
}

// --- Database Helper ---
class DatabaseHelper {
  static final DatabaseHelper instance = DatabaseHelper._init();
  static Database? _database;

  DatabaseHelper._init();

  Future<Database> get database async {
    // Skip database on web platform - SQLite not supported
    if (kIsWeb) {
      throw UnsupportedError(
          'Database operations are not supported on web platform');
    }
    if (_database != null) return _database!;
    _database = await _initDB('nutrition.db');
    return _database!;
  }

  Future<Database> _initDB(String filePath) async {
    final dbPath = await getDatabasesPath();
    final path = path_package.join(dbPath, filePath);
    return await openDatabase(
      path,
      version:
          6, // Level 8: Increment version for health monitoring tables (vital_readings, risk_assessments, health_alerts)
      onCreate: _createDB,
      onUpgrade: _onUpgrade,
    );
  }

  Future _onUpgrade(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      // Add portion_size column with default value 100
      await db.execute(
          'ALTER TABLE meals ADD COLUMN portion_size REAL DEFAULT 100');
    }
    // Level 4: Add mood tracking table
    if (oldVersion < 3) {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS moods (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          mood TEXT NOT NULL,
          date TEXT NOT NULL,
          timestamp TEXT NOT NULL
        )
      ''');
    }
    // Level 6: Add meal plan table
    if (oldVersion < 4) {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS meal_plans (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          day_name TEXT NOT NULL,
          meal_type TEXT NOT NULL,
          items TEXT NOT NULL,
          calories REAL NOT NULL,
          total_daily_calories REAL NOT NULL,
          created_at TEXT NOT NULL
        )
      ''');
    }
    // Level 7: Add weight tracking, notifications, and streak tables
    if (oldVersion < 5) {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS weight_entries (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          weight REAL NOT NULL,
          date TEXT NOT NULL,
          bmi REAL
        )
      ''');
      await db.execute('''
        CREATE TABLE IF NOT EXISTS notification_settings (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          water_reminder INTEGER NOT NULL DEFAULT 0,
          water_interval INTEGER NOT NULL DEFAULT 2,
          meal_reminder INTEGER NOT NULL DEFAULT 0,
          meal_times TEXT NOT NULL DEFAULT '',
          sleep_reminder INTEGER NOT NULL DEFAULT 0,
          sleep_time TEXT NOT NULL DEFAULT '22:00'
        )
      ''');
      await db.execute('''
        CREATE TABLE IF NOT EXISTS streak_tracking (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          streak_type TEXT NOT NULL UNIQUE,
          streak_count INTEGER NOT NULL DEFAULT 0,
          last_action_date TEXT NOT NULL
        )
      ''');
    }
    // Level 8: Add health monitoring tables
    if (oldVersion < 6) {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS vital_readings (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          user_id TEXT NOT NULL,
          timestamp TEXT NOT NULL,
          heart_rate INTEGER,
          systolic_bp INTEGER,
          diastolic_bp INTEGER,
          blood_sugar REAL,
          temperature REAL,
          spo2 INTEGER
        )
      ''');
      await db.execute('''
        CREATE TABLE IF NOT EXISTS risk_assessments (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          user_id TEXT NOT NULL,
          timestamp TEXT NOT NULL,
          risk_score REAL NOT NULL,
          severity_level TEXT NOT NULL,
          detected_risks TEXT NOT NULL,
          ai_explanation TEXT
        )
      ''');
      await db.execute('''
        CREATE TABLE IF NOT EXISTS health_alerts (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          user_id TEXT NOT NULL,
          timestamp TEXT NOT NULL,
          alert_type TEXT NOT NULL,
          severity TEXT NOT NULL,
          message TEXT NOT NULL,
          is_read INTEGER NOT NULL DEFAULT 0,
          last_shown_time TEXT
        )
      ''');
      await db.execute('''
        CREATE TABLE IF NOT EXISTS patient_profile (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          patient_name TEXT NOT NULL,
          patient_id TEXT NOT NULL,
          room_number TEXT,
          bed_number TEXT,
          doctor_email TEXT,
          timestamp TEXT NOT NULL
        )
      ''');
    }
  }

  Future _createDB(Database db, int version) async {
    await db.execute('''
      CREATE TABLE meals (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        calories REAL NOT NULL,
        protein REAL NOT NULL,
        fat REAL NOT NULL,
        carbs REAL NOT NULL,
        date TEXT NOT NULL,
        meal_type TEXT NOT NULL,
        portion_size REAL DEFAULT 100
      )
    ''');

    // Level 4: Mood table
    await db.execute('''
      CREATE TABLE moods (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        mood TEXT NOT NULL,
        date TEXT NOT NULL,
        timestamp TEXT NOT NULL
      )
    ''');

    // Level 6: Meal plan table
    await db.execute('''
      CREATE TABLE meal_plans (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        day_name TEXT NOT NULL,
        meal_type TEXT NOT NULL,
        items TEXT NOT NULL,
        calories REAL NOT NULL,
        total_daily_calories REAL NOT NULL,
        created_at TEXT NOT NULL
      )
    ''');

    // Level 7: Weight tracking table
    await db.execute('''
      CREATE TABLE weight_entries (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        weight REAL NOT NULL,
        date TEXT NOT NULL,
        bmi REAL
      )
    ''');

    // Level 7: Notification settings table
    await db.execute('''
      CREATE TABLE notification_settings (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        water_reminder INTEGER NOT NULL DEFAULT 0,
        water_interval INTEGER NOT NULL DEFAULT 2,
        meal_reminder INTEGER NOT NULL DEFAULT 0,
        meal_times TEXT NOT NULL DEFAULT '',
        sleep_reminder INTEGER NOT NULL DEFAULT 0,
        sleep_time TEXT NOT NULL DEFAULT '22:00'
      )
    ''');

    // Level 7: Streak tracking table
    await db.execute('''
      CREATE TABLE streak_tracking (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        streak_type TEXT NOT NULL UNIQUE,
        streak_count INTEGER NOT NULL DEFAULT 0,
        last_action_date TEXT NOT NULL
      )
    ''');

    // Health Monitoring tables
    await db.execute('''
      CREATE TABLE vital_readings (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        user_id TEXT NOT NULL,
        timestamp TEXT NOT NULL,
        heart_rate INTEGER,
        systolic_bp INTEGER,
        diastolic_bp INTEGER,
        blood_sugar REAL,
        temperature REAL,
        spo2 INTEGER
      )
    ''');

    await db.execute('''
      CREATE TABLE risk_assessments (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        user_id TEXT NOT NULL,
        timestamp TEXT NOT NULL,
        risk_score REAL NOT NULL,
        severity_level TEXT NOT NULL,
        detected_risks TEXT NOT NULL,
        ai_explanation TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE health_alerts (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        user_id TEXT NOT NULL,
        timestamp TEXT NOT NULL,
        alert_type TEXT NOT NULL,
        severity TEXT NOT NULL,
        message TEXT NOT NULL,
        is_read INTEGER NOT NULL DEFAULT 0,
        last_shown_time TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE patient_profile (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        patient_name TEXT NOT NULL,
        patient_id TEXT NOT NULL,
        room_number TEXT,
        bed_number TEXT,
        doctor_email TEXT,
        timestamp TEXT NOT NULL
      )
    ''');
  }

  Future<int> insertMeal(Map<String, dynamic> meal) async {
    final db = await database;
    return await db.insert('meals', meal);
  }

  Future<List<Map<String, dynamic>>> getMealsByDate(String date) async {
    final db = await database;
    return await db.query('meals', where: 'date = ?', whereArgs: [date]);
  }

  Future<List<Map<String, dynamic>>> getRecentMeals(int days) async {
    final db = await database;
    final now = DateTime.now();
    final startDate = now.subtract(Duration(days: days));
    final dateStr = DateFormat('yyyy-MM-dd').format(startDate);

    return await db.query(
      'meals',
      where: 'date >= ?',
      whereArgs: [dateStr],
      orderBy: 'date DESC, id DESC',
    );
  }

  Future<Map<String, double>> getDailyTotals(String date) async {
    final db = await database;
    final result = await db.rawQuery('''
      SELECT 
        SUM(calories) as totalCalories,
        SUM(protein) as totalProtein,
        SUM(fat) as totalFat,
        SUM(carbs) as totalCarbs
      FROM meals
      WHERE date = ?
    ''', [date]);

    if (result.isNotEmpty && result.first['totalCalories'] != null) {
      return {
        'calories': (result.first['totalCalories'] as num).toDouble(),
        'protein': (result.first['totalProtein'] as num).toDouble(),
        'fat': (result.first['totalFat'] as num).toDouble(),
        'carbs': (result.first['totalCarbs'] as num).toDouble(),
      };
    }
    return {'calories': 0, 'protein': 0, 'fat': 0, 'carbs': 0};
  }

  Future<int> deleteMeal(int id) async {
    final db = await database;
    return await db.delete('meals', where: 'id = ?', whereArgs: [id]);
  }

  Future<int> updateMeal(int id, Map<String, dynamic> meal) async {
    final db = await database;
    return await db.update('meals', meal, where: 'id = ?', whereArgs: [id]);
  }

  // Level 4: Mood tracking methods
  Future<int> insertMood(MoodEntry mood) async {
    final db = await database;
    return await db.insert('moods', mood.toMap());
  }

  Future<List<MoodEntry>> getMoodsByDateRange(
      String startDate, String endDate) async {
    final db = await database;
    final results = await db.query(
      'moods',
      where: 'date >= ? AND date <= ?',
      whereArgs: [startDate, endDate],
      orderBy: 'timestamp DESC',
    );
    return results
        .map((m) => MoodEntry(
              id: m['id'] as int?,
              mood: m['mood'] as String,
              date: m['date'] as String,
              timestamp: m['timestamp'] as String,
            ))
        .toList();
  }

  Future<MoodEntry?> getTodayMood() async {
    final today = DateFormat('yyyy-MM-dd').format(DateTime.now());
    final db = await database;
    final results = await db.query(
      'moods',
      where: 'date = ?',
      whereArgs: [today],
      orderBy: 'timestamp DESC',
      limit: 1,
    );
    if (results.isEmpty) return null;
    final m = results.first;
    return MoodEntry(
      id: m['id'] as int?,
      mood: m['mood'] as String,
      date: m['date'] as String,
      timestamp: m['timestamp'] as String,
    );
  }

  // Level 4: Streak calculation
  Future<int> calculateStreak() async {
    final db = await database;
    final now = DateTime.now();
    int streak = 0;

    for (int i = 0; i < 365; i++) {
      final checkDate = now.subtract(Duration(days: i));
      final dateStr = DateFormat('yyyy-MM-dd').format(checkDate);

      final count = Sqflite.firstIntValue(await db.rawQuery(
              'SELECT COUNT(*) FROM meals WHERE date = ?', [dateStr])) ??
          0;

      if (count > 0) {
        streak++;
      } else {
        break; // Streak broken
      }
    }

    return streak;
  }

  // Level 6: Meal Plan Methods
  Future<void> saveMealPlan(WeeklyMealPlan plan) async {
    final db = await database;
    // Clear existing plan
    await db.delete('meal_plans');

    // Insert new plan
    for (var day in plan.days) {
      for (var meal in day.meals) {
        await db.insert('meal_plans', {
          'day_name': day.dayName,
          'meal_type': meal.mealType,
          'items': meal.items.join('|'),
          'calories': meal.calories,
          'total_daily_calories': day.totalCalories,
          'created_at': day.createdAt,
        });
      }
    }
  }

  Future<WeeklyMealPlan?> loadMealPlan() async {
    final db = await database;
    final results =
        await db.query('meal_plans', orderBy: 'day_name, meal_type');

    if (results.isEmpty) return null;

    // Group by day
    Map<String, List<MealPlanItem>> dayMeals = {};
    Map<String, double> dayCalories = {};
    Map<String, String> dayCreatedAt = {};

    for (var row in results) {
      final dayName = row['day_name'] as String;
      final mealType = row['meal_type'] as String;
      final items = (row['items'] as String).split('|');
      final calories = row['calories'] as double;
      final totalCal = row['total_daily_calories'] as double;
      final createdAt = row['created_at'] as String;

      dayMeals.putIfAbsent(dayName, () => []);
      dayMeals[dayName]!.add(MealPlanItem(
        mealType: mealType,
        items: items,
        calories: calories,
      ));
      dayCalories[dayName] = totalCal;
      dayCreatedAt[dayName] = createdAt;
    }

    // Convert to MealPlanDay objects
    List<MealPlanDay> days = [];
    for (var dayName in dayMeals.keys) {
      days.add(MealPlanDay(
        dayName: dayName,
        meals: dayMeals[dayName]!,
        totalCalories: dayCalories[dayName]!,
        createdAt: dayCreatedAt[dayName]!,
      ));
    }

    return WeeklyMealPlan(days: days);
  }

  Future<void> clearMealPlan() async {
    final db = await database;
    await db.delete('meal_plans');
  }

  Future<MealPlanDay?> loadDailyMealPlan(String dayName) async {
    final db = await database;
    final results = await db.query(
      'meal_plans',
      where: 'day_name = ?',
      whereArgs: [dayName],
      orderBy: 'meal_type',
    );

    if (results.isEmpty) return null;

    List<MealPlanItem> meals = [];
    double totalCalories = 0;
    String createdAt = '';

    for (var row in results) {
      final mealType = row['meal_type'] as String;
      final items = (row['items'] as String).split('|');
      final calories = row['calories'] as double;
      totalCalories = row['total_daily_calories'] as double;
      createdAt = row['created_at'] as String;

      meals.add(MealPlanItem(
        mealType: mealType,
        items: items,
        calories: calories,
      ));
    }

    return MealPlanDay(
      dayName: dayName,
      meals: meals,
      totalCalories: totalCalories,
      createdAt: createdAt,
    );
  }

  // Level 7: Weight Tracking Methods
  Future<int> insertWeight(WeightEntry entry) async {
    final db = await database;
    return await db.insert('weight_entries', entry.toMap());
  }

  Future<List<WeightEntry>> getWeightHistory() async {
    final db = await database;
    final results = await db.query('weight_entries', orderBy: 'date DESC');
    return results.map((map) => WeightEntry.fromMap(map)).toList();
  }

  Future<Map<String, dynamic>> getWeightStats() async {
    final entries = await getWeightHistory();
    if (entries.isEmpty) {
      return {'current': 0.0, 'highest': 0.0, 'lowest': 0.0};
    }

    final current = entries.first.weight;
    final highest =
        entries.map((e) => e.weight).reduce((a, b) => a > b ? a : b);
    final lowest = entries.map((e) => e.weight).reduce((a, b) => a < b ? a : b);

    return {'current': current, 'highest': highest, 'lowest': lowest};
  }

  // Level 7: Notification Settings Methods
  Future<int> saveNotificationSettings(NotificationSettings settings) async {
    final db = await database;
    // Check if settings exist
    final existing = await db.query('notification_settings', limit: 1);
    if (existing.isEmpty) {
      return await db.insert('notification_settings', settings.toMap());
    } else {
      await db.update('notification_settings', settings.toMap(),
          where: 'id = ?', whereArgs: [existing.first['id']]);
      return existing.first['id'] as int;
    }
  }

  Future<NotificationSettings?> getNotificationSettings() async {
    final db = await database;
    final results = await db.query('notification_settings', limit: 1);
    if (results.isEmpty) return null;
    return NotificationSettings.fromMap(results.first);
  }

  // Level 7: Streak Tracking Methods
  Future<void> updateStreak(String streakType) async {
    final db = await database;
    final today = DateFormat('yyyy-MM-dd').format(DateTime.now());

    // Get existing streak
    final existing = await db.query('streak_tracking',
        where: 'streak_type = ?', whereArgs: [streakType]);

    if (existing.isEmpty) {
      // Create new streak
      await db.insert('streak_tracking', {
        'streak_type': streakType,
        'streak_count': 1,
        'last_action_date': today,
      });
    } else {
      final lastDate = existing.first['last_action_date'] as String;
      final currentCount = existing.first['streak_count'] as int;

      if (lastDate == today) {
        // Already logged today, do nothing
        return;
      }

      final lastDateTime = DateTime.parse(lastDate);
      final todayDateTime = DateTime.parse(today);
      final difference = todayDateTime.difference(lastDateTime).inDays;

      int newCount;
      if (difference == 1) {
        // Continue streak
        newCount = currentCount + 1;
      } else {
        // Reset streak
        newCount = 1;
      }

      await db.update(
          'streak_tracking',
          {
            'streak_count': newCount,
            'last_action_date': today,
          },
          where: 'streak_type = ?',
          whereArgs: [streakType]);
    }
  }

  Future<int> getStreak(String streakType) async {
    final db = await database;
    final results = await db.query('streak_tracking',
        where: 'streak_type = ?', whereArgs: [streakType]);
    if (results.isEmpty) return 0;

    final lastDate = results.first['last_action_date'] as String;
    final today = DateFormat('yyyy-MM-dd').format(DateTime.now());
    final yesterday = DateFormat('yyyy-MM-dd')
        .format(DateTime.now().subtract(const Duration(days: 1)));

    // If last action was today or yesterday, return count; otherwise reset
    if (lastDate == today || lastDate == yesterday) {
      return results.first['streak_count'] as int;
    }
    return 0;
  }

  Future<int> getTotalStreak() async {
    final mealStreak = await getStreak('meal');
    final waterStreak = await getStreak('water');
    final moodStreak = await getStreak('mood');
    return (mealStreak + waterStreak + moodStreak) ~/ 3; // Average
  }

  // --- HEALTH MONITORING DATABASE METHODS ---

  Future<int> insertVitalReading(VitalReading reading) async {
    if (kIsWeb) {
      // Web: Store in SharedPreferences
      final prefs = await SharedPreferences.getInstance();
      final vitalsJson = prefs.getString('web_vitals') ?? '[]';
      final List<dynamic> vitalsList = jsonDecode(vitalsJson);
      vitalsList.add(reading.toMap());
      await prefs.setString('web_vitals', jsonEncode(vitalsList));
      return vitalsList.length;
    }
    final db = await database;
    return await db.insert('vital_readings', reading.toMap());
  }

  Future<List<VitalReading>> getRecentVitals(String userId, int count) async {
    if (kIsWeb) {
      // Web: Get from SharedPreferences
      final prefs = await SharedPreferences.getInstance();
      final vitalsJson = prefs.getString('web_vitals') ?? '[]';
      final List<dynamic> vitalsList = jsonDecode(vitalsJson);
      final userVitals = vitalsList
          .map((v) => VitalReading.fromMap(v as Map<String, dynamic>))
          .where((v) => v.userId == userId)
          .toList()
        ..sort((a, b) => b.timestamp.compareTo(a.timestamp));
      return userVitals.take(count).toList();
    }
    final db = await database;
    final results = await db.query(
      'vital_readings',
      where: 'user_id = ?',
      whereArgs: [userId],
      orderBy: 'timestamp DESC',
      limit: count,
    );
    return results.map((map) => VitalReading.fromMap(map)).toList();
  }

  Future<VitalReading?> getLatestVital(String userId) async {
    final vitals = await getRecentVitals(userId, 1);
    return vitals.isEmpty ? null : vitals.first;
  }

  Future<int> insertRiskAssessment(RiskAssessment assessment) async {
    if (kIsWeb) {
      // Web: Store in SharedPreferences
      final prefs = await SharedPreferences.getInstance();
      final assessmentsJson = prefs.getString('web_risk_assessments') ?? '[]';
      final List<dynamic> assessmentsList = jsonDecode(assessmentsJson);
      assessmentsList.add(assessment.toMap());
      await prefs.setString(
          'web_risk_assessments', jsonEncode(assessmentsList));
      return assessmentsList.length;
    }
    final db = await database;
    return await db.insert('risk_assessments', assessment.toMap());
  }

  Future<RiskAssessment?> getLatestRiskAssessment(String userId) async {
    if (kIsWeb) {
      final prefs = await SharedPreferences.getInstance();
      final assessmentsJson = prefs.getString('web_risk_assessments') ?? '[]';
      final List<dynamic> assessmentsList = jsonDecode(assessmentsJson);
      final userAssessments = assessmentsList
          .map((a) => RiskAssessment.fromMap(a as Map<String, dynamic>))
          .where((a) => a.userId == userId)
          .toList()
        ..sort((a, b) => b.timestamp.compareTo(a.timestamp));
      if (userAssessments.isEmpty) return null;
      return userAssessments.first;
    }
    final db = await database;
    final results = await db.query(
      'risk_assessments',
      where: 'user_id = ?',
      whereArgs: [userId],
      orderBy: 'timestamp DESC',
      limit: 1,
    );
    if (results.isEmpty) return null;
    return RiskAssessment.fromMap(results.first);
  }

  Future<List<RiskAssessment>> getRecentRiskAssessments(
      String userId, int count) async {
    if (kIsWeb) {
      final prefs = await SharedPreferences.getInstance();
      final assessmentsJson = prefs.getString('web_risk_assessments') ?? '[]';
      final List<dynamic> assessmentsList = jsonDecode(assessmentsJson);
      final userAssessments = assessmentsList
          .map((a) => RiskAssessment.fromMap(a as Map<String, dynamic>))
          .where((a) => a.userId == userId)
          .toList()
        ..sort((a, b) => b.timestamp.compareTo(a.timestamp));
      return userAssessments.take(count).toList();
    }
    final db = await database;
    final results = await db.query(
      'risk_assessments',
      where: 'user_id = ?',
      whereArgs: [userId],
      orderBy: 'timestamp DESC',
      limit: count,
    );
    return results.map((map) => RiskAssessment.fromMap(map)).toList();
  }

  Future<int> insertHealthAlert(HealthAlert alert) async {
    final db = await database;
    return await db.insert('health_alerts', alert.toMap());
  }

  Future<List<HealthAlert>> getUnreadAlerts(String userId) async {
    final db = await database;
    final results = await db.query(
      'health_alerts',
      where: 'user_id = ? AND is_read = 0',
      whereArgs: [userId],
      orderBy: 'timestamp DESC',
    );
    return results.map((map) => HealthAlert.fromMap(map)).toList();
  }

  Future<void> markAlertAsRead(int alertId) async {
    final db = await database;
    await db.update(
      'health_alerts',
      {'is_read': 1},
      where: 'id = ?',
      whereArgs: [alertId],
    );
  }

  Future<bool> shouldShowAlert(String userId, String alertType) async {
    final db = await database;
    final results = await db.query(
      'health_alerts',
      where: 'user_id = ? AND alert_type = ?',
      whereArgs: [userId, alertType],
      orderBy: 'last_shown_time DESC',
      limit: 1,
    );

    if (results.isEmpty) return true;

    final lastShown = results.first['last_shown_time'] as String?;
    if (lastShown == null) return true;

    final lastShownTime = DateTime.parse(lastShown);
    final now = DateTime.now();
    final hoursSinceLastShown = now.difference(lastShownTime).inHours;

    return hoursSinceLastShown >= 24; // Don't repeat within 24 hours
  }

  Future<void> updateAlertLastShown(int alertId) async {
    final db = await database;
    await db.update(
      'health_alerts',
      {'last_shown_time': DateTime.now().toIso8601String()},
      where: 'id = ?',
      whereArgs: [alertId],
    );
  }

  // --- PATIENT PROFILE DATABASE METHODS ---
  Future<int> savePatientProfile(PatientProfile profile) async {
    if (kIsWeb) {
      // Web: Store in SharedPreferences
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('web_patient_profile', jsonEncode(profile.toMap()));
      return 1;
    }
    final db = await database;
    // Delete existing profile (only one profile allowed)
    await db.delete('patient_profile');
    return await db.insert('patient_profile', profile.toMap());
  }

  Future<PatientProfile?> getPatientProfile() async {
    if (kIsWeb) {
      // Web: Get from SharedPreferences
      final prefs = await SharedPreferences.getInstance();
      final profileJson = prefs.getString('web_patient_profile');
      if (profileJson == null) return null;
      return PatientProfile.fromMap(
          jsonDecode(profileJson) as Map<String, dynamic>);
    }
    final db = await database;
    final result = await db.query(
      'patient_profile',
      orderBy: 'timestamp DESC',
      limit: 1,
    );
    if (result.isEmpty) return null;
    return PatientProfile.fromMap(result.first);
  }
}

// --- RISK MONITORING ENGINE ---

// --- VITAL STATUS ANALYZER ---
class VitalStatusAnalyzer {
  static VitalStatus analyzeHeartRate(int? heartRate) {
    if (heartRate == null) {
      return VitalStatus(
        name: 'Heart Rate',
        normalRange: '60-100 bpm',
        status: 'Normal',
        explanation: 'Not measured',
        statusColor: Colors.grey,
      );
    }

    if (heartRate >= 60 && heartRate <= 100) {
      return VitalStatus(
        name: 'Heart Rate',
        userValue: '$heartRate bpm',
        normalRange: '60-100 bpm',
        status: 'Normal',
        explanation: 'Heart rate is within healthy range',
        statusColor: Colors.green,
      );
    } else if (heartRate < 50) {
      return VitalStatus(
        name: 'Heart Rate',
        userValue: '$heartRate bpm',
        normalRange: '60-100 bpm',
        status: 'Critical',
        explanation: 'Very low heart rate - may indicate bradycardia',
        statusColor: Colors.red,
      );
    } else if (heartRate < 60) {
      return VitalStatus(
        name: 'Heart Rate',
        userValue: '$heartRate bpm',
        normalRange: '60-100 bpm',
        status: 'Warning',
        explanation: 'Below normal range - monitor closely',
        statusColor: Colors.orange,
      );
    } else if (heartRate <= 110) {
      return VitalStatus(
        name: 'Heart Rate',
        userValue: '$heartRate bpm',
        normalRange: '60-100 bpm',
        status: 'Warning',
        explanation: 'Slightly elevated - may be due to activity or stress',
        statusColor: Colors.orange,
      );
    } else {
      return VitalStatus(
        name: 'Heart Rate',
        userValue: '$heartRate bpm',
        normalRange: '60-100 bpm',
        status: 'Critical',
        explanation: 'High heart rate - seek medical attention if persistent',
        statusColor: Colors.red,
      );
    }
  }

  static VitalStatus analyzeBloodPressure(int? systolic, int? diastolic) {
    if (systolic == null || diastolic == null) {
      return VitalStatus(
        name: 'Blood Pressure',
        normalRange: '<120/<80 mmHg',
        status: 'Normal',
        explanation: 'Not measured',
        statusColor: Colors.grey,
      );
    }

    if (systolic < 120 && diastolic < 80) {
      return VitalStatus(
        name: 'Blood Pressure',
        userValue: '$systolic/$diastolic mmHg',
        normalRange: '<120/<80 mmHg',
        status: 'Normal',
        explanation: 'Blood pressure is optimal',
        statusColor: Colors.green,
      );
    } else if (systolic < 90 || diastolic < 60) {
      return VitalStatus(
        name: 'Blood Pressure',
        userValue: '$systolic/$diastolic mmHg',
        normalRange: '<120/<80 mmHg',
        status: 'Critical',
        explanation: 'Low blood pressure - may cause dizziness',
        statusColor: Colors.red,
      );
    } else if (systolic >= 140 || diastolic >= 90) {
      return VitalStatus(
        name: 'Blood Pressure',
        userValue: '$systolic/$diastolic mmHg',
        normalRange: '<120/<80 mmHg',
        status: 'Critical',
        explanation: 'High blood pressure - consult healthcare provider',
        statusColor: Colors.red,
      );
    } else {
      return VitalStatus(
        name: 'Blood Pressure',
        userValue: '$systolic/$diastolic mmHg',
        normalRange: '<120/<80 mmHg',
        status: 'Warning',
        explanation: 'Elevated - lifestyle changes recommended',
        statusColor: Colors.orange,
      );
    }
  }

  static VitalStatus analyzeBloodSugar(double? bloodSugar) {
    if (bloodSugar == null) {
      return VitalStatus(
        name: 'Blood Sugar',
        normalRange: '70-140 mg/dL',
        status: 'Normal',
        explanation: 'Not measured',
        statusColor: Colors.grey,
      );
    }

    if (bloodSugar >= 70 && bloodSugar <= 140) {
      return VitalStatus(
        name: 'Blood Sugar',
        userValue: '${bloodSugar.toInt()} mg/dL',
        normalRange: '70-140 mg/dL',
        status: 'Normal',
        explanation: 'Blood glucose level is healthy',
        statusColor: Colors.green,
      );
    } else if (bloodSugar < 70) {
      return VitalStatus(
        name: 'Blood Sugar',
        userValue: '${bloodSugar.toInt()} mg/dL',
        normalRange: '70-140 mg/dL',
        status: 'Critical',
        explanation: 'Low blood sugar - eat something with carbs immediately',
        statusColor: Colors.red,
      );
    } else if (bloodSugar <= 180) {
      return VitalStatus(
        name: 'Blood Sugar',
        userValue: '${bloodSugar.toInt()} mg/dL',
        normalRange: '70-140 mg/dL',
        status: 'Warning',
        explanation: 'Elevated glucose - reduce sugar intake',
        statusColor: Colors.orange,
      );
    } else {
      return VitalStatus(
        name: 'Blood Sugar',
        userValue: '${bloodSugar.toInt()} mg/dL',
        normalRange: '70-140 mg/dL',
        status: 'Critical',
        explanation: 'High blood sugar - consult healthcare provider',
        statusColor: Colors.red,
      );
    }
  }

  static VitalStatus analyzeTemperature(double? temperature) {
    if (temperature == null) {
      return VitalStatus(
        name: 'Temperature',
        normalRange: '36.1-37.2 °C',
        status: 'Normal',
        explanation: 'Not measured',
        statusColor: Colors.grey,
      );
    }

    if (temperature >= 36.1 && temperature <= 37.2) {
      return VitalStatus(
        name: 'Temperature',
        userValue: '${temperature.toStringAsFixed(1)} °C',
        normalRange: '36.1-37.2 °C',
        status: 'Normal',
        explanation: 'Body temperature is normal',
        statusColor: Colors.green,
      );
    } else if (temperature < 36.0) {
      return VitalStatus(
        name: 'Temperature',
        userValue: '${temperature.toStringAsFixed(1)} °C',
        normalRange: '36.1-37.2 °C',
        status: 'Warning',
        explanation: 'Low body temperature - warm up and monitor',
        statusColor: Colors.orange,
      );
    } else if (temperature >= 38.0) {
      return VitalStatus(
        name: 'Temperature',
        userValue: '${temperature.toStringAsFixed(1)} °C',
        normalRange: '36.1-37.2 °C',
        status: 'Critical',
        explanation: 'Fever detected - rest and consult doctor if persistent',
        statusColor: Colors.red,
      );
    } else {
      return VitalStatus(
        name: 'Temperature',
        userValue: '${temperature.toStringAsFixed(1)} °C',
        normalRange: '36.1-37.2 °C',
        status: 'Warning',
        explanation: 'Mild fever - monitor and stay hydrated',
        statusColor: Colors.orange,
      );
    }
  }

  static VitalStatus analyzeSpO2(int? spo2) {
    if (spo2 == null) {
      return VitalStatus(
        name: 'SpO₂ (Oxygen)',
        normalRange: '≥95%',
        status: 'Normal',
        explanation: 'Not measured',
        statusColor: Colors.grey,
      );
    }

    if (spo2 >= 95) {
      return VitalStatus(
        name: 'SpO₂ (Oxygen)',
        userValue: '$spo2%',
        normalRange: '≥95%',
        status: 'Normal',
        explanation: 'Oxygen saturation is excellent',
        statusColor: Colors.green,
      );
    } else if (spo2 >= 92) {
      return VitalStatus(
        name: 'SpO₂ (Oxygen)',
        userValue: '$spo2%',
        normalRange: '≥95%',
        status: 'Warning',
        explanation: 'Slightly low oxygen - deep breathing may help',
        statusColor: Colors.orange,
      );
    } else if (spo2 >= 90) {
      return VitalStatus(
        name: 'SpO₂ (Oxygen)',
        userValue: '$spo2%',
        normalRange: '≥95%',
        status: 'Critical',
        explanation: 'Low oxygen saturation - seek medical attention',
        statusColor: Colors.red,
      );
    } else {
      return VitalStatus(
        name: 'SpO₂ (Oxygen)',
        userValue: '$spo2%',
        normalRange: '≥95%',
        status: 'Critical',
        explanation: 'CRITICAL low oxygen - seek emergency care immediately',
        statusColor: Colors.red,
      );
    }
  }

  static List<VitalStatus> analyzeAllVitals(VitalReading vitals) {
    return [
      analyzeHeartRate(vitals.heartRate),
      analyzeBloodPressure(vitals.systolicBP, vitals.diastolicBP),
      analyzeBloodSugar(vitals.bloodSugar),
      analyzeTemperature(vitals.temperature),
      analyzeSpO2(vitals.spo2),
    ];
  }
}

class RiskMonitoringEngine {
  static Future<RiskAssessment> evaluateRisk({
    required VitalReading currentVitals,
    required List<VitalReading> recentHistory,
    required UserProfile userProfile,
  }) async {
    double riskScore = 0.0;
    List<String> risks = [];

    // Rule 1: Heart Rate Analysis
    if (currentVitals.heartRate != null) {
      final hr = currentVitals.heartRate!;
      if (hr < 50) {
        riskScore += 15;
        risks.add('Low heart rate detected (${hr} bpm)');
      } else if (hr > 100 && hr <= 110) {
        riskScore += 10;
        risks.add('Elevated heart rate (${hr} bpm)');
      } else if (hr > 110) {
        riskScore += 25;
        risks.add('High heart rate detected (${hr} bpm)');
      }

      // Check persistence across history
      if (recentHistory.length >= 2) {
        final persistentHighHR = recentHistory
            .where((v) => v.heartRate != null && v.heartRate! > 100)
            .length;
        if (persistentHighHR >= 2) {
          riskScore += 15;
          risks.add('Persistent elevated heart rate detected');
        }
      }
    }

    // Rule 2: Blood Pressure Analysis
    if (currentVitals.systolicBP != null && currentVitals.diastolicBP != null) {
      final sys = currentVitals.systolicBP!;
      final dia = currentVitals.diastolicBP!;

      if (sys >= 140 || dia >= 90) {
        riskScore += 30;
        risks.add('High blood pressure detected ($sys/$dia mmHg)');
      } else if (sys >= 130 || dia >= 85) {
        riskScore += 15;
        risks.add('Elevated blood pressure ($sys/$dia mmHg)');
      } else if (sys < 90 || dia < 60) {
        riskScore += 20;
        risks.add('Low blood pressure detected ($sys/$dia mmHg)');
      }

      // Check persistence
      if (recentHistory.length >= 3) {
        final persistentHighBP = recentHistory
            .where((v) => v.systolicBP != null && v.systolicBP! >= 140)
            .length;
        if (persistentHighBP >= 2) {
          riskScore += 20;
          risks.add('Persistent high BP over multiple readings');
        }
      }
    }

    // Rule 3: Blood Sugar Analysis
    if (currentVitals.bloodSugar != null) {
      final bs = currentVitals.bloodSugar!;
      if (bs > 180) {
        riskScore += 30;
        risks.add('High blood sugar detected (${bs.toInt()} mg/dL)');
      } else if (bs > 140) {
        riskScore += 15;
        risks.add('Elevated blood sugar (${bs.toInt()} mg/dL)');
      } else if (bs < 70) {
        riskScore += 25;
        risks.add('Low blood sugar detected (${bs.toInt()} mg/dL)');
      }
    }

    // Rule 4: SpO2 Analysis (CRITICAL)
    if (currentVitals.spo2 != null) {
      final spo2 = currentVitals.spo2!;
      if (spo2 < 90) {
        riskScore += 50; // CRITICAL
        risks.add('CRITICAL: Very low oxygen saturation ($spo2%)');
      } else if (spo2 < 92) {
        riskScore += 30;
        risks.add('Low oxygen saturation detected ($spo2%)');
      } else if (spo2 < 95) {
        riskScore += 10;
        risks.add('Slightly low oxygen saturation ($spo2%)');
      }
    }

    // Rule 5: Temperature Analysis
    if (currentVitals.temperature != null) {
      final temp = currentVitals.temperature!;
      if (temp >= 38.0) {
        riskScore += 20;
        risks.add('Fever detected (${temp.toStringAsFixed(1)}°C)');
      } else if (temp >= 37.5) {
        riskScore += 10;
        risks.add('Mild fever (${temp.toStringAsFixed(1)}°C)');
      } else if (temp < 36.0) {
        riskScore += 15;
        risks.add('Low body temperature (${temp.toStringAsFixed(1)}°C)');
      }
    }

    // Cap risk score at 100
    riskScore = riskScore.clamp(0, 100);

    // Determine severity level
    String severity;
    if (riskScore <= 30) {
      severity = 'Low';
    } else if (riskScore <= 60) {
      severity = 'Medium';
    } else if (riskScore <= 80) {
      severity = 'High';
    } else {
      severity = 'Critical';
    }

    return RiskAssessment(
      userId: currentVitals.userId,
      timestamp: DateTime.now().toIso8601String(),
      riskScore: riskScore,
      severityLevel: severity,
      detectedRisks: risks,
    );
  }

  static Future<String?> generateAIExplanation({
    required RiskAssessment currentAssessment,
    required List<RiskAssessment> recentHistory,
  }) async {
    // Only generate if severity is Medium or higher
    if (currentAssessment.severityLevel == 'Low') return null;

    // Check for trends
    if (recentHistory.length >= 2) {
      final prevAssessment = recentHistory[1];
      final scoreDiff = currentAssessment.riskScore - prevAssessment.riskScore;

      if (scoreDiff > 20) {
        return 'Your health risk has increased significantly. ${currentAssessment.detectedRisks.join('. ')}. Please consult a healthcare provider if symptoms persist.';
      } else if (scoreDiff > 10) {
        return 'A moderate increase in health risk was detected. ${currentAssessment.detectedRisks.first}. Monitor your vitals closely.';
      } else if (currentAssessment.severityLevel == 'High' ||
          currentAssessment.severityLevel == 'Critical') {
        return 'Multiple concerning vital signs detected: ${currentAssessment.detectedRisks.take(2).join(', ')}. Seek medical attention.';
      }
    }

    return null;
  }
}

// Level 7: Enhanced Notification Service with Advanced Features
class NotificationService {
  static final NotificationService instance = NotificationService._init();
  static final FlutterLocalNotificationsPlugin _notifications =
      FlutterLocalNotificationsPlugin();

  NotificationService._init();

  Future<void> initialize() async {
    try {
      tz_data.initializeTimeZones();
      // Set default timezone to local
      final String timeZoneName = DateTime.now().timeZoneName;
      tz.setLocalLocation(tz.getLocation(
          timeZoneName.isNotEmpty ? timeZoneName : 'Asia/Kolkata'));
      print('Timezone initialized: ${tz.local.name}');
    } catch (e) {
      print('Timezone error, using default: $e');
      tz.setLocalLocation(tz.getLocation('Asia/Kolkata'));
    }

    const androidSettings =
        AndroidInitializationSettings('@mipmap/ic_launcher');
    const iosSettings = DarwinInitializationSettings(
      requestAlertPermission: true,
      requestBadgePermission: true,
      requestSoundPermission: true,
    );
    const initSettings = InitializationSettings(
      android: androidSettings,
      iOS: iosSettings,
    );

    await _notifications.initialize(initSettings);
    print('Notification service initialized');

    // Request notification permissions for Android 13+ (API 33+)
    final androidImplementation =
        _notifications.resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();
    if (androidImplementation != null) {
      final granted =
          await androidImplementation.requestNotificationsPermission();
      print('Notification permission granted: $granted');

      // Request exact alarm permission for Android 12+ (API 31+)
      final exactAlarmGranted =
          await androidImplementation.requestExactAlarmsPermission();
      print('Exact alarm permission granted: $exactAlarmGranted');
    }

    // Create notification channels with specific sounds and vibrations
    await _createNotificationChannels();
    print('Notification channels created');
  }

  Future<void> _createNotificationChannels() async {
    // Skip notification channels on web platform
    if (kIsWeb) {
      print('Skipping notification channels on web platform');
      return;
    }

    // Water channel - Light ping, short vibration, blue/teal
    final AndroidNotificationChannel waterChannel = AndroidNotificationChannel(
      'water_channel',
      'Water Reminders',
      description: 'Stay hydrated throughout the day',
      importance: Importance.max,
      enableVibration: true,
      vibrationPattern: Int64List.fromList([0, 500, 250, 500]),
      playSound: true,
      sound: const RawResourceAndroidNotificationSound('notification'),
    );

    // Meal channel - Soft ding, no vibration, orange
    final AndroidNotificationChannel mealChannel = AndroidNotificationChannel(
      'meal_channel',
      'Meal Logging Reminders',
      description: 'Remember to log your meals',
      importance: Importance.max,
      enableVibration: true,
      vibrationPattern: Int64List.fromList([0, 300, 100, 300]),
      playSound: true,
      sound: const RawResourceAndroidNotificationSound('notification'),
    );

    // Sleep channel - Calm chime, no vibration, purple
    final AndroidNotificationChannel sleepChannel = AndroidNotificationChannel(
      'sleep_channel',
      'Sleep Reminders',
      description: 'Bedtime reminders for better rest',
      importance: Importance.max,
      enableVibration: true,
      vibrationPattern: Int64List.fromList([0, 400, 200, 400]),
      playSound: true,
      sound: const RawResourceAndroidNotificationSound('notification'),
    );

    await _notifications
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>()
        ?.createNotificationChannel(waterChannel);
    await _notifications
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>()
        ?.createNotificationChannel(mealChannel);
    await _notifications
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>()
        ?.createNotificationChannel(sleepChannel);
  }

  // Water reminder - Interval based (1-4 hours)
  Future<void> scheduleWaterReminder(int intervalHours) async {
    try {
      if (intervalHours < 1 || intervalHours > 4) {
        print('Invalid interval hours: $intervalHours');
        return;
      }

      // Cancel existing water reminders
      for (int i = 1; i <= 12; i++) {
        await _notifications.cancel(i);
      }

      // Schedule new interval reminders
      for (int i = 1; i <= 12; i++) {
        await _notifications.zonedSchedule(
          i,
          '💧 Time to Drink Water!',
          'Stay hydrated for better health',
          tz.TZDateTime.now(tz.local).add(Duration(hours: intervalHours * i)),
          const NotificationDetails(
            android: AndroidNotificationDetails(
              'water_channel',
              'Water Reminders',
              channelDescription: 'Stay hydrated throughout the day',
              importance: Importance.high,
              priority: Priority.high,
              icon: 'water_icon',
              color: Color(0xFF4ECDC4),
            ),
            iOS: DarwinNotificationDetails(),
          ),
          androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
        );
      }
    } catch (e) {
      print('Error scheduling water reminder: $e');
    }
  }

  // Water reminder - Test mode (1 minute for demo)
  Future<void> scheduleWaterTestReminder() async {
    try {
      await _notifications.cancel(999);

      await _notifications.zonedSchedule(
        999,
        '💧 Test Water Reminder!',
        'This is a demo reminder - it works!',
        tz.TZDateTime.now(tz.local).add(const Duration(minutes: 1)),
        const NotificationDetails(
          android: AndroidNotificationDetails(
            'water_channel',
            'Water Reminders',
            channelDescription: 'Stay hydrated throughout the day',
            importance: Importance.high,
            priority: Priority.high,
            icon: 'water_icon',
            color: Color(0xFF4ECDC4),
          ),
          iOS: DarwinNotificationDetails(),
        ),
        androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
      );
    } catch (e) {
      print('Error scheduling water test reminder: $e');
    }
  }

  // Meal reminders - Exact times (Breakfast, Lunch, Dinner)
  Future<void> scheduleMealReminder(String mealType, String time) async {
    try {
      if (time.isEmpty) {
        print('Empty time provided for meal reminder');
        return;
      }

      final parts = time.split(':');
      if (parts.length != 2) {
        print('Invalid time format: $time');
        return;
      }

      final hour = int.tryParse(parts[0]);
      final minute = int.tryParse(parts[1]);

      if (hour == null ||
          minute == null ||
          hour < 0 ||
          hour > 23 ||
          minute < 0 ||
          minute > 59) {
        print('Invalid time values: hour=$hour, minute=$minute');
        return;
      }

      int id = 100;
      String title = '🍽️ Time to Log Your Meal!';
      String body = 'Track your nutrition';

      if (mealType == 'breakfast') {
        id = 100;
        title = '🌅 Breakfast Time!';
        body = 'Remember to log your breakfast';
      } else if (mealType == 'lunch') {
        id = 101;
        title = '☀️ Lunch Time!';
        body = 'Don\'t forget to log your lunch';
      } else if (mealType == 'dinner') {
        id = 102;
        title = '🌙 Dinner Time!';
        body = 'Time to log your dinner';
      }

      await _notifications.cancel(id);

      await _notifications.zonedSchedule(
        id,
        title,
        body,
        _nextInstanceOfTime(hour, minute),
        const NotificationDetails(
          android: AndroidNotificationDetails(
            'meal_channel',
            'Meal Logging Reminders',
            channelDescription: 'Remember to log your meals',
            importance: Importance.high,
            priority: Priority.high,
            icon: 'meal_icon',
            color: Color(0xFFFFB75E),
          ),
          iOS: DarwinNotificationDetails(),
        ),
        androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
        matchDateTimeComponents: DateTimeComponents.time,
      );
    } catch (e) {
      print('Error scheduling meal reminder: $e');
    }
  }

  // Sleep reminder - Exact bedtime
  Future<void> scheduleSleepReminder(String time, bool windDown) async {
    try {
      if (time.isEmpty) {
        print('Empty time provided for sleep reminder');
        return;
      }

      final parts = time.split(':');
      if (parts.length != 2) {
        print('Invalid time format: $time');
        return;
      }

      final hour = int.tryParse(parts[0]);
      final minute = int.tryParse(parts[1]);

      if (hour == null ||
          minute == null ||
          hour < 0 ||
          hour > 23 ||
          minute < 0 ||
          minute > 59) {
        print('Invalid time values: hour=$hour, minute=$minute');
        return;
      }

      // Cancel existing sleep reminders
      await _notifications.cancel(200);
      await _notifications.cancel(201);

      // Main sleep reminder
      await _notifications.zonedSchedule(
        200,
        '😴 Bedtime!',
        'Time to wind down and get quality rest',
        _nextInstanceOfTime(hour, minute),
        const NotificationDetails(
          android: AndroidNotificationDetails(
            'sleep_channel',
            'Sleep Reminders',
            channelDescription: 'Bedtime reminders for better rest',
            importance: Importance.high,
            priority: Priority.high,
            icon: 'sleep_icon',
            color: Color(0xFF667EEA),
          ),
          iOS: DarwinNotificationDetails(),
        ),
        androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
        matchDateTimeComponents: DateTimeComponents.time,
      );

      // Wind-down reminder (1 hour before)
      if (windDown) {
        final windDownHour = hour - 1;
        await _notifications.zonedSchedule(
          201,
          '🌙 Wind Down Time',
          'Start preparing for bed in 1 hour',
          _nextInstanceOfTime(windDownHour >= 0 ? windDownHour : 23, minute),
          const NotificationDetails(
            android: AndroidNotificationDetails(
              'sleep_channel',
              'Sleep Reminders',
              channelDescription: 'Bedtime reminders for better rest',
              importance: Importance.high,
              priority: Priority.high,
              icon: 'sleep_icon',
              color: Color(0xFF667EEA),
            ),
            iOS: DarwinNotificationDetails(),
          ),
          androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
          matchDateTimeComponents: DateTimeComponents.time,
        );
      }
    } catch (e) {
      print('Error scheduling sleep reminder: $e');
    }
  }

  tz.TZDateTime _nextInstanceOfTime(int hour, int minute) {
    final now = tz.TZDateTime.now(tz.local);
    var scheduledDate =
        tz.TZDateTime(tz.local, now.year, now.month, now.day, hour, minute);
    if (scheduledDate.isBefore(now)) {
      scheduledDate = scheduledDate.add(const Duration(days: 1));
    }
    return scheduledDate;
  }

  Future<void> cancelAll() async {
    await _notifications.cancelAll();
  }

  Future<void> cancelWaterReminders() async {
    for (int i = 1; i <= 12; i++) {
      await _notifications.cancel(i);
    }
    await _notifications.cancel(999);
  }

  Future<void> cancelMealReminders() async {
    await _notifications.cancel(100);
    await _notifications.cancel(101);
    await _notifications.cancel(102);
  }

  Future<void> cancelSleepReminders() async {
    await _notifications.cancel(200);
    await _notifications.cancel(201);
  }

  // Send immediate test notification
  Future<void> sendTestNotification() async {
    try {
      await _notifications.show(
        9999,
        '🎉 Test Notification',
        'Notifications are working! You should see and hear this.',
        NotificationDetails(
          android: AndroidNotificationDetails(
            'water_channel',
            'Water Reminders',
            channelDescription: 'Stay hydrated throughout the day',
            importance: Importance.max,
            priority: Priority.high,
            playSound: true,
            enableVibration: true,
            vibrationPattern: Int64List.fromList([0, 500, 250, 500]),
            sound: const RawResourceAndroidNotificationSound('notification'),
            icon: '@mipmap/ic_launcher',
            color: const Color(0xFF4ECDC4),
            showWhen: true,
            styleInformation: const BigTextStyleInformation(
              'If you see this notification with sound and vibration, everything is working correctly!',
              contentTitle: '🎉 Test Notification',
            ),
          ),
          iOS: const DarwinNotificationDetails(
            presentAlert: true,
            presentBadge: true,
            presentSound: true,
            sound: 'default',
          ),
        ),
      );
      print('Test notification sent successfully');
    } catch (e) {
      print('Error sending test notification: $e');
    }
  }

  // Request permissions manually
  Future<bool> requestPermissions() async {
    try {
      final androidImplementation =
          _notifications.resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>();
      if (androidImplementation != null) {
        final granted =
            await androidImplementation.requestNotificationsPermission();
        print('Notification permission granted: $granted');

        final exactAlarmGranted =
            await androidImplementation.requestExactAlarmsPermission();
        print('Exact alarm permission granted: $exactAlarmGranted');

        return granted == true;
      }
      return false;
    } catch (e) {
      print('Error requesting permissions: $e');
      return false;
    }
  }
}

// --- Entry Point ---
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Level 7: Initialize notification service
  await NotificationService.instance.initialize();

  final prefs = await SharedPreferences.getInstance();
  final savedIp = prefs.getString('ollamaIp');
  if (savedIp != null && savedIp.isNotEmpty) {
    ollamaBaseUrl = 'http://$savedIp:11434';
    print('Loaded saved Ollama IP: $ollamaBaseUrl');
  }

  try {
    await dotenv.load(fileName: ".env");
    geminiApiKey = dotenv.env['GEMINI_API_KEY'] ?? '';

    if (geminiApiKey.isEmpty) {
      print('ERROR: GEMINI_API_KEY not found in .env file.');
      print('NOTE: LogMeal 401 error means invalid/missing API token.');
    } else {
      print('Scan API keys loaded successfully.');
      print(
          '🔑 Loaded API Key (first 20 chars): ${geminiApiKey.substring(0, geminiApiKey.length > 20 ? 20 : geminiApiKey.length)}...');
      print('🔑 API Key length: ${geminiApiKey.length} characters');
    }

    if (geminiApiKey.isNotEmpty) {
      print('✅ Gemini API key loaded - cloud AI available!');
    } else {
      print('⚠️ No Gemini API key - only Ollama available');
    }

    // Initialize EmailJS service
    EmailAlertService.initialize();
  } catch (e) {
    print('ERROR loading .env file: $e');
  }

  runApp(const NutritionApp());
}

// --- Main App Widget ---
// --- Main App Widget ---
// --- Main App Widget ---
class NutritionApp extends StatefulWidget {
  const NutritionApp({super.key});

  @override
  State<NutritionApp> createState() => _NutritionAppState();
}

class _NutritionAppState extends State<NutritionApp> {
  ThemeMode _themeMode = ThemeMode.system;

  // Public getter for theme mode
  ThemeMode get themeMode => _themeMode;

  @override
  void initState() {
    super.initState();
    _loadThemePreference();
  }

  Future<void> _loadThemePreference() async {
    final prefs = await SharedPreferences.getInstance();
    final themeStr = prefs.getString('themeMode') ?? 'system';
    setState(() {
      _themeMode = themeStr == 'light'
          ? ThemeMode.light
          : themeStr == 'dark'
              ? ThemeMode.dark
              : ThemeMode.system;
    });
  }

  void updateTheme(ThemeMode mode) {
    setState(() {
      _themeMode = mode;
    });
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'AI Nutrition Coach',
      themeMode: _themeMode,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF00897B),
          brightness: Brightness.light,
        ),
        scaffoldBackgroundColor: const Color(0xFFF8FAFB),
        useMaterial3: true,
        appBarTheme: const AppBarTheme(
          backgroundColor: Colors.transparent,
          elevation: 0,
          foregroundColor: Color(0xFF1A1A1A),
          centerTitle: true,
          titleTextStyle: TextStyle(
            color: Color(0xFF1A1A1A),
            fontSize: 22,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.5,
          ),
        ),
        bottomNavigationBarTheme: const BottomNavigationBarThemeData(
          selectedItemColor: Color(0xFF00897B),
          unselectedItemColor: Color(0xFF9E9E9E),
          backgroundColor: Colors.white,
          type: BottomNavigationBarType.fixed,
          elevation: 8,
          selectedLabelStyle:
              TextStyle(fontWeight: FontWeight.w600, fontSize: 12),
          unselectedLabelStyle: TextStyle(fontSize: 11),
        ),
        cardTheme: CardThemeData(
          elevation: 2,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          color: Colors.white,
        ),
      ),
      darkTheme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF00897B),
          brightness: Brightness.dark,
        ),
        scaffoldBackgroundColor: const Color(0xFF121212),
        useMaterial3: true,
        appBarTheme: const AppBarTheme(
          backgroundColor: Colors.transparent,
          elevation: 0,
          foregroundColor: Colors.white,
          centerTitle: true,
          titleTextStyle: TextStyle(
            color: Colors.white,
            fontSize: 22,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.5,
          ),
        ),
        bottomNavigationBarTheme: const BottomNavigationBarThemeData(
          selectedItemColor: Color(0xFF4ECDC4),
          unselectedItemColor: Color(0xFF757575),
          backgroundColor: Color(0xFF1E1E1E),
          type: BottomNavigationBarType.fixed,
          elevation: 8,
          selectedLabelStyle:
              TextStyle(fontWeight: FontWeight.w600, fontSize: 12),
          unselectedLabelStyle: TextStyle(fontSize: 11),
        ),
        cardTheme: CardThemeData(
          elevation: 2,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          color: const Color(0xFF1E1E1E),
        ),
      ),
      home: const MainAppShell(),
      debugShowCheckedModeBanner: false,
    );
  }
}

// --- Main Navigation Shell ---
class MainAppShell extends StatefulWidget {
  const MainAppShell({super.key});

  @override
  State<MainAppShell> createState() => _MainAppShellState();
}

class _MainAppShellState extends State<MainAppShell> {
  int _selectedIndex = 0;

  static final List<Widget> _widgetOptions = <Widget>[
    const HomePage(),
    const ScanPage(),
    const HealthInsightsPage(),
    const ChatPage(),
    const ProfilePage(),
  ];

  void _onItemTapped(int index) {
    setState(() {
      _selectedIndex = index;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _selectedIndex,
        children: _widgetOptions,
      ),
      bottomNavigationBar: Container(
        decoration: BoxDecoration(
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.05),
              blurRadius: 10,
              offset: const Offset(0, -2),
            ),
          ],
        ),
        child: BottomNavigationBar(
          items: const <BottomNavigationBarItem>[
            BottomNavigationBarItem(
              icon: Icon(Icons.home_outlined, size: 26),
              activeIcon: Icon(Icons.home_rounded, size: 26),
              label: 'Home',
            ),
            BottomNavigationBarItem(
              icon: Icon(Icons.camera_alt_outlined, size: 26),
              activeIcon: Icon(Icons.camera_alt_rounded, size: 26),
              label: 'Scan',
            ),
            BottomNavigationBarItem(
              icon: Icon(Icons.insights_rounded, size: 26),
              activeIcon: Icon(Icons.insights, size: 26),
              label: 'Insights',
            ),
            BottomNavigationBarItem(
              icon: Icon(Icons.chat_bubble_outline_rounded, size: 26),
              activeIcon: Icon(Icons.chat_bubble_rounded, size: 26),
              label: 'Chat',
            ),
            BottomNavigationBarItem(
              icon: Icon(Icons.person_outline_rounded, size: 26),
              activeIcon: Icon(Icons.person_rounded, size: 26),
              label: 'Profile',
            ),
          ],
          currentIndex: _selectedIndex,
          onTap: _onItemTapped,
        ),
      ),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

// Now your _HomePageState class follows

// --- Beautiful Home Page ---
class _HomePageState extends State<HomePage> {
  String userName = 'User';
  String userGoal = 'Maintain health';
  Map<String, double> todayTotals = {
    'calories': 0,
    'protein': 0,
    'fat': 0,
    'carbs': 0
  };
  double dailyCalorieGoal = 2000;
  Map<String, double> dailyMacroGoals = {
    'protein': 125,
    'fat': 61,
    'carbs': 238
  };

  // Level 4: Water tracking
  double waterConsumed = 0;
  double waterGoal = 2500; // ml

  // Level 4: Streak
  int currentStreak = 0;

  // Level 4: Custom goals (null = use calculated)
  double? customCalorieGoal;
  double? customProteinGoal;
  double? customFatGoal;
  double? customCarbsGoal;

  // Health Monitoring
  RiskAssessment? latestRiskAssessment;
  VitalReading? latestVitals;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    final prefs = await SharedPreferences.getInstance();
    final today = DateFormat('yyyy-MM-dd').format(DateTime.now());

    // Try to load database data - will skip on web
    Map<String, dynamic> totals = {};
    RiskAssessment? riskAssessment;
    VitalReading? vitals;
    int streak = 0;

    if (!kIsWeb) {
      try {
        totals = await DatabaseHelper.instance.getDailyTotals(today);

        // Load health monitoring data
        final userId = prefs.getString('name') ?? 'user';
        riskAssessment =
            await DatabaseHelper.instance.getLatestRiskAssessment(userId);
        vitals = await DatabaseHelper.instance.getLatestVital(userId);

        // Level 7: Load combined streak from all tracking types
        streak = await DatabaseHelper.instance.getTotalStreak();
      } catch (e) {
        print('Database operations not supported on this platform');
      }
    }

    // Level 4: Load water tracking
    final lastWaterDate = prefs.getString('lastWaterDate') ?? '';
    if (lastWaterDate == today) {
      waterConsumed = prefs.getDouble('waterConsumed') ?? 0;
    } else {
      waterConsumed = 0;
      await prefs.setString('lastWaterDate', today);
      await prefs.setDouble('waterConsumed', 0);
    }
    waterGoal = prefs.getDouble('waterGoal') ?? 2500;

    currentStreak = streak;

    // Level 4: Load custom goals
    customCalorieGoal = prefs.getDouble('customCalorieGoal');
    customProteinGoal = prefs.getDouble('customProteinGoal');
    customFatGoal = prefs.getDouble('customFatGoal');
    customCarbsGoal = prefs.getDouble('customCarbsGoal');

    // Calculate daily calorie goal using Level 1 BMR formula
    final weight = double.tryParse(prefs.getString('weight') ?? '') ?? 0;
    final height = double.tryParse(prefs.getString('height') ?? '') ?? 0;
    final age = int.tryParse(prefs.getString('age') ?? '') ?? 0;
    final gender = prefs.getString('gender') ?? 'Prefer not to say';
    final activityLevel = prefs.getString('activityLevel') ?? 'Moderate';
    final goal = prefs.getString('goal') ?? 'Maintain health';

    double calorieGoal = 2000; // Default
    if (weight > 0 && height > 0 && age > 0) {
      calorieGoal = _calculateDailyCalorieTarget(
        weight: weight,
        height: height,
        age: age,
        gender: gender,
        activityLevel: activityLevel,
        goal: goal,
      );
    }

    // Level 4: Use custom goals if set
    if (customCalorieGoal != null) calorieGoal = customCalorieGoal!;

    if (mounted) {
      setState(() {
        userName = prefs.getString('name') ?? 'User';
        userGoal = goal;
        todayTotals = totals.isNotEmpty
            ? totals
                .map((key, value) => MapEntry(key, (value as num).toDouble()))
            : {};
        dailyCalorieGoal = calorieGoal;
        latestRiskAssessment = riskAssessment;
        latestVitals = vitals;

        // Level 4: Use custom macro goals if set
        if (customProteinGoal != null ||
            customFatGoal != null ||
            customCarbsGoal != null) {
          dailyMacroGoals = {
            'protein': customProteinGoal ??
                _calculateMacroGoals(calorieGoal)['protein']!,
            'fat': customFatGoal ?? _calculateMacroGoals(calorieGoal)['fat']!,
            'carbs':
                customCarbsGoal ?? _calculateMacroGoals(calorieGoal)['carbs']!,
          };
        } else {
          dailyMacroGoals = _calculateMacroGoals(calorieGoal);
        }
      });
    }
  }

  // Same BMR calculation from Level 1 Health Insights
  double _calculateDailyCalorieTarget({
    required double weight,
    required double height,
    required int age,
    required String gender,
    required String activityLevel,
    required String goal,
  }) {
    double bmr;
    if (gender == 'Male') {
      bmr = (10 * weight) + (6.25 * height) - (5 * age) + 5;
    } else if (gender == 'Female') {
      bmr = (10 * weight) + (6.25 * height) - (5 * age) - 161;
    } else {
      bmr = (10 * weight) + (6.25 * height) - (5 * age) - 78;
    }

    double tdee;
    switch (activityLevel) {
      case 'Sedentary':
        tdee = bmr * 1.2;
        break;
      case 'Light':
        tdee = bmr * 1.375;
        break;
      case 'Moderate':
        tdee = bmr * 1.55;
        break;
      case 'Active':
        tdee = bmr * 1.725;
        break;
      case 'Very Active':
        tdee = bmr * 1.9;
        break;
      default:
        tdee = bmr * 1.55;
    }

    double targetCalories;
    switch (goal) {
      case 'Weight Loss':
        targetCalories = tdee - 500;
        break;
      case 'Weight Gain':
        targetCalories = tdee + 500;
        break;
      case 'Muscle Building':
        targetCalories = tdee + 300;
        break;
      default:
        targetCalories = tdee;
    }

    return targetCalories;
  }

  Map<String, double> _calculateMacroGoals(double calories) {
    final proteinGrams = (calories * 0.25 / 4).round().toDouble();
    final fatGrams = (calories * 0.275 / 9).round().toDouble();
    final carbGrams = (calories * 0.475 / 4).round().toDouble();

    return {
      'protein': proteinGrams,
      'fat': fatGrams,
      'carbs': carbGrams,
    };
  }

  // Level 6: Weekly Meal Plan generation moved to MealPlanHelper class
  // (Removed duplicate code - see MealPlanHelper.generateMealPlan())

  @override
  Widget build(BuildContext context) {
    final hour = DateTime.now().hour;
    String greeting = hour < 12
        ? 'Good Morning'
        : (hour < 17 ? 'Good Afternoon' : 'Good Evening');

    return Scaffold(
      body: RefreshIndicator(
        onRefresh: _loadData,
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(24.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 40),
              FadeInAnimation(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(greeting,
                              style: AppTextStyles.bodyMedium
                                  .copyWith(color: AppColors.textSecondary)),
                          const SizedBox(height: AppSpacing.sm),
                          Text(userName, style: AppTextStyles.h1),
                        ],
                      ),
                    ),
                    // Level 4: Streak Badge
                    if (currentStreak > 0)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: AppSpacing.lg, vertical: AppSpacing.md),
                        decoration: BoxDecoration(
                          gradient:
                              LinearGradient(colors: AppColors.orangeGradient),
                          borderRadius: BorderRadius.circular(AppRadius.xl),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.orange.withOpacity(0.3),
                              blurRadius: 12,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        child: Row(
                          children: [
                            const Text('🔥', style: TextStyle(fontSize: 20)),
                            const SizedBox(width: AppSpacing.sm),
                            Text(
                              '$currentStreak',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.xl),

              // Level 4: Water Tracking
              _buildWaterTracker(),
              const SizedBox(height: AppSpacing.xl),

              // Level 3: Circular Progress Ring for Daily Calories
              _buildCircularProgressRing(),
              const SizedBox(height: AppSpacing.xl),

              // Daily Calorie Goal Progress (Level 2)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(20),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withOpacity(0.05),
                      blurRadius: 15,
                      offset: const Offset(0, 5),
                    )
                  ],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('Daily Goal',
                            style: TextStyle(
                                fontSize: 18, fontWeight: FontWeight.bold)),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 6),
                          decoration: BoxDecoration(
                            color: _getGoalStatusColor().withOpacity(0.1),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(
                            _getGoalStatus(),
                            style: TextStyle(
                              color: _getGoalStatusColor(),
                              fontWeight: FontWeight.w600,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          '${todayTotals['calories']?.round() ?? 0} kcal',
                          style: TextStyle(
                            fontSize: 28,
                            fontWeight: FontWeight.bold,
                            color: _getGoalStatusColor(),
                          ),
                        ),
                        Text(
                          '/ ${dailyCalorieGoal.round()} kcal',
                          style: TextStyle(
                            fontSize: 18,
                            color: Colors.grey[600],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: LinearProgressIndicator(
                        value:
                            (todayTotals['calories'] ?? 0) / dailyCalorieGoal,
                        minHeight: 12,
                        backgroundColor: Colors.grey[200],
                        valueColor: AlwaysStoppedAnimation<Color>(
                            _getGoalStatusColor()),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      _getRemainingCaloriesText(),
                      style: TextStyle(
                        fontSize: 14,
                        color: Colors.grey[700],
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),

              // Level 3: Macro Percentage Bar
              _buildMacroPercentageBar(),
              const SizedBox(height: 24),

              // Today's Progress Card
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                      colors: [Color(0xFF00897B), Color(0xFF4DB6AC)]),
                  borderRadius: BorderRadius.circular(20),
                  boxShadow: [
                    BoxShadow(
                        color: Color(0xFF00897B).withOpacity(0.3),
                        blurRadius: 20,
                        offset: Offset(0, 10))
                  ],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Row(
                      children: [
                        Icon(Icons.today_rounded,
                            color: Colors.white, size: 28),
                        SizedBox(width: 12),
                        Text('Today\'s Nutrition',
                            style: TextStyle(
                                color: Colors.white,
                                fontSize: 18,
                                fontWeight: FontWeight.w600)),
                      ],
                    ),
                    const SizedBox(height: 20),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        _buildNutrientDisplay('Calories',
                            '${todayTotals['calories']?.round() ?? 0}', 'kcal'),
                        _buildNutrientDisplay(
                            'Protein',
                            '${todayTotals['protein']?.toStringAsFixed(1) ?? 0}',
                            'g'),
                        _buildNutrientDisplay(
                            'Carbs',
                            '${todayTotals['carbs']?.toStringAsFixed(1) ?? 0}',
                            'g'),
                        _buildNutrientDisplay(
                            'Fat',
                            '${todayTotals['fat']?.toStringAsFixed(1) ?? 0}',
                            'g'),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.xxxl),

              // Health Monitoring Card
              FadeInAnimation(
                delay: const Duration(milliseconds: 350),
                child: _buildHealthMonitoringCard(),
              ),
              const SizedBox(height: AppSpacing.xxxl),

              // Quick Actions
              FadeInAnimation(
                delay: const Duration(milliseconds: 400),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Quick Actions', style: AppTextStyles.h3),
                    const SizedBox(height: AppSpacing.lg),
                    Row(
                      children: [
                        Expanded(
                          child: _buildActionCard(
                            icon: Icons.camera_alt_rounded,
                            title: 'Scan Food',
                            color: const Color(0xFFFF6B6B),
                            onTap: () => context
                                .findAncestorStateOfType<_MainAppShellState>()
                                ?.setState(() => context
                                    .findAncestorStateOfType<
                                        _MainAppShellState>()!
                                    ._selectedIndex = 1),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.md),
                        Expanded(
                          child: _buildActionCard(
                            icon: Icons.history_rounded,
                            title: 'View History',
                            color: AppColors.primaryTeal,
                            onTap: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                    builder: (context) => MealHistoryPage())),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.md),
                    Row(
                      children: [
                        Expanded(
                          child: _buildActionCard(
                            icon: Icons.restaurant_menu_rounded,
                            title: 'Meal Plan',
                            color: Colors.orange.shade600,
                            onTap: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                    builder: (context) =>
                                        const MealPlanGeneratorPage())),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.md),
                        Expanded(
                          child: _buildActionCard(
                            icon: Icons.emoji_emotions_rounded,
                            title: 'Track Mood',
                            color: Colors.purple.shade400,
                            onTap: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                    builder: (context) =>
                                        const MoodTrackerPage())),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.md),
                    Row(
                      children: [
                        Expanded(
                          child: _buildActionCard(
                            icon: Icons.analytics_rounded,
                            title: 'Analytics',
                            color: Colors.blue.shade600,
                            onTap: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                    builder: (context) => AnalyticsPage())),
                          ),
                        ),
                        const SizedBox(width: AppSpacing.md),
                        Expanded(
                          child: _buildActionCard(
                            icon: Icons.notifications_active_rounded,
                            title: 'Reminders',
                            color: Colors.deepPurple.shade400,
                            onTap: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                    builder: (context) =>
                                        const NotificationSettingsPage())),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.xl),

              // Feature Cards (NOW FUNCTIONAL)
              FadeInAnimation(
                delay: const Duration(milliseconds: 600),
                child: Column(
                  children: [
                    InkWell(
                      onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                              builder: (context) => HealthInsightsPage())),
                      child: _buildFeatureCard(
                        icon: Icons.fitness_center_rounded,
                        title: 'Health Insights',
                        description: 'Get personalized recommendations',
                        gradient: AppColors.orangeGradient,
                      ),
                    ),
                    const SizedBox(height: 16),
                    InkWell(
                      onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                              builder: (context) => const TriageAgentScreen())),
                      child: _buildFeatureCard(
                        icon: Icons.psychology_rounded,
                        title: '🧠 AI Risk Triage Agent',
                        description:
                            'Autonomous ML-based patient risk prioritization',
                        gradient: const [Color(0xFF3949AB), Color(0xFF5E35B1)],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildNutrientDisplay(String label, String value, String unit) {
    return Column(
      children: [
        Text(value,
            style: const TextStyle(
                color: Colors.white,
                fontSize: 24,
                fontWeight: FontWeight.bold)),
        Text(unit,
            style:
                TextStyle(color: Colors.white.withOpacity(0.8), fontSize: 12)),
        const SizedBox(height: 4),
        Text(label,
            style:
                TextStyle(color: Colors.white.withOpacity(0.9), fontSize: 13)),
      ],
    );
  }

  // Level 5: Modernized Action Card with uniform sizing
  Widget _buildActionCard({
    required IconData icon,
    required String title,
    required Color color,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        child: Container(
          height: 120,
          padding: const EdgeInsets.all(AppSpacing.lg),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [color, color.withOpacity(0.8)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(AppRadius.lg),
            boxShadow: [
              BoxShadow(
                color: color.withOpacity(0.35),
                blurRadius: 12,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.all(AppSpacing.md),
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.25),
                  borderRadius: BorderRadius.circular(AppRadius.md),
                ),
                child: Icon(icon, color: Colors.white, size: 28),
              ),
              const SizedBox(height: AppSpacing.sm),
              Text(
                title,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.3,
                ),
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ),
    );
  }

  // Level 2: Goal status helpers
  Color _getGoalStatusColor() {
    final eaten = todayTotals['calories'] ?? 0;
    final goal = dailyCalorieGoal;
    final percentage = eaten / goal;

    if (percentage >= 1.1) return Colors.red; // Exceeded by 10%+
    if (percentage >= 0.95) return Colors.orange; // Close to goal
    if (percentage >= 0.7) return Colors.green; // On track
    return const Color(0xFF00897B); // Under goal
  }

  String _getGoalStatus() {
    final eaten = todayTotals['calories'] ?? 0;
    final goal = dailyCalorieGoal;
    final percentage = eaten / goal;

    if (percentage >= 1.1) return '⚠️ Over Goal';
    if (percentage >= 0.95) return '✓ Near Goal';
    if (percentage >= 0.7) return '✓ On Track';
    return '📊 Getting Started';
  }

  String _getRemainingCaloriesText() {
    final eaten = todayTotals['calories'] ?? 0;
    final remaining = dailyCalorieGoal - eaten;

    if (remaining > 0) {
      return '🍽️ You can still eat ${remaining.round()} kcal today';
    } else if (remaining >= -100) {
      return '👌 Right on target!';
    } else {
      return '⚠️ ${(-remaining).round()} kcal over your goal';
    }
  }

  // Level 4: Water Tracking Widget
  Widget _buildWaterTracker() {
    final percentage = (waterConsumed / waterGoal).clamp(0.0, 1.0);
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: isDarkMode
              ? [const Color(0xFF1E3A5F), const Color(0xFF2D5F8D)]
              : [Colors.blue.shade50, Colors.blue.shade100],
        ),
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.blue.withOpacity(0.1),
            blurRadius: 15,
            offset: const Offset(0, 5),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Icon(Icons.water_drop, color: Colors.blue.shade600, size: 24),
                  const SizedBox(width: 8),
                  Text(
                    'Water Intake',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: isDarkMode ? Colors.white : Colors.black87,
                    ),
                  ),
                ],
              ),
              Text(
                '${waterConsumed.toInt()} / ${waterGoal.toInt()} ml',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color:
                      isDarkMode ? Colors.blue.shade200 : Colors.blue.shade800,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          // Progress Bar
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: LinearProgressIndicator(
              value: percentage,
              minHeight: 12,
              backgroundColor: isDarkMode
                  ? Colors.blue.shade900.withOpacity(0.3)
                  : Colors.blue.shade200,
              valueColor: AlwaysStoppedAnimation<Color>(
                percentage >= 1.0 ? Colors.green : Colors.blue.shade600,
              ),
            ),
          ),
          const SizedBox(height: 16),
          // Buttons
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: () => _addWater(250),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('250ml'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.blue.shade600,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: () => _addWater(500),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('500ml'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.blue.shade600,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              ElevatedButton.icon(
                onPressed: _resetWater,
                icon: const Icon(Icons.refresh, size: 18),
                label: const Text('Reset'),
                style: ElevatedButton.styleFrom(
                  backgroundColor:
                      isDarkMode ? Colors.grey.shade700 : Colors.grey.shade300,
                  foregroundColor: isDarkMode ? Colors.white : Colors.black87,
                  padding:
                      const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // Level 4: Water Management Methods
  Future<void> _addWater(double amount) async {
    setState(() {
      waterConsumed += amount;
    });
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble('waterConsumed', waterConsumed);
    await prefs.setString('lastWaterDate', DateTime.now().toIso8601String());

    // Level 7: Update water streak
    await DatabaseHelper.instance.updateStreak('water');
    currentStreak = await DatabaseHelper.instance.getTotalStreak();
    setState(() {});
  }

  Future<void> _resetWater() async {
    setState(() {
      waterConsumed = 0;
    });
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble('waterConsumed', 0);
    await prefs.setString('lastWaterDate', DateTime.now().toIso8601String());
  }

  // Level 3 + 5: Animated Circular Progress Ring
  Widget _buildCircularProgressRing() {
    final eaten = todayTotals['calories'] ?? 0;
    final goal = dailyCalorieGoal;
    final percentage = (eaten / goal).clamp(0.0, 1.0);
    final color = _getGoalStatusColor();
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;

    return FadeInAnimation(
      delay: const Duration(milliseconds: 200),
      child: Container(
        padding: const EdgeInsets.all(AppSpacing.xl),
        decoration: BoxDecoration(
          color: isDarkMode ? AppColors.cardDark : AppColors.cardLight,
          borderRadius: BorderRadius.circular(AppRadius.xl),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.06),
              blurRadius: 16,
              offset: const Offset(0, 4),
            )
          ],
        ),
        child: Column(
          children: [
            Text('Daily Calorie Progress', style: AppTextStyles.h4),
            const SizedBox(height: AppSpacing.xl),
            AnimatedProgressRing(
              value: percentage,
              size: 160,
              gradientColors: AppColors.tealGradient,
              strokeWidth: 12,
              center: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    eaten.round().toString(),
                    style: TextStyle(
                      fontSize: 36,
                      fontWeight: FontWeight.bold,
                      color: color,
                    ),
                  ),
                  Text(
                    'of ${goal.round()} kcal',
                    style: AppTextStyles.bodySmall,
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSpacing.xl),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                _buildStatColumn(
                    'Protein',
                    '${todayTotals['protein']?.round() ?? 0}g',
                    Icons.fitness_center_rounded),
                _buildStatColumn(
                    'Carbs',
                    '${todayTotals['carbs']?.round() ?? 0}g',
                    Icons.bakery_dining_rounded),
                _buildStatColumn('Fat', '${todayTotals['fat']?.round() ?? 0}g',
                    Icons.water_drop_rounded),
              ],
            ),
            const SizedBox(height: AppSpacing.lg),
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.lg,
                vertical: AppSpacing.md,
              ),
              decoration: BoxDecoration(
                color: color.withOpacity(0.1),
                borderRadius: BorderRadius.circular(AppRadius.md),
              ),
              child: Row(
                children: [
                  Icon(_getGoalStatusIcon(), color: color, size: 20),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text(
                      _getRemainingCaloriesText(),
                      style: TextStyle(
                        color: color,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStatColumn(String label, String value, IconData icon) {
    return Column(
      children: [
        Icon(icon, size: 24, color: AppColors.primaryTeal),
        const SizedBox(height: AppSpacing.xs),
        Text(value, style: AppTextStyles.h4.copyWith(fontSize: 18)),
        const SizedBox(height: 2),
        Text(label, style: AppTextStyles.bodySmall),
      ],
    );
  }

  IconData _getGoalStatusIcon() {
    final eaten = todayTotals['calories'] ?? 0;
    final percentage = eaten / dailyCalorieGoal;

    if (percentage >= 1.1) return Icons.warning_rounded;
    if (percentage >= 0.95) return Icons.check_circle_rounded;
    if (percentage >= 0.7) return Icons.trending_up_rounded;
    return Icons.info_outline_rounded;
  }

  // Level 3: Macro Percentage Bar
  Widget _buildMacroPercentageBar() {
    final protein = todayTotals['protein'] ?? 0;
    final carbs = todayTotals['carbs'] ?? 0;
    final fat = todayTotals['fat'] ?? 0;

    final proteinCals = protein * 4;
    final carbsCals = carbs * 4;
    final fatCals = fat * 9;
    final totalCals = proteinCals + carbsCals + fatCals;

    final proteinPercent = totalCals > 0 ? (proteinCals / totalCals) : 0.33;
    final carbsPercent = totalCals > 0 ? (carbsCals / totalCals) : 0.33;
    final fatPercent = totalCals > 0 ? (fatCals / totalCals) : 0.34;

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.04),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Macro Distribution',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          const SizedBox(height: 16),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Row(
              children: [
                if (proteinPercent > 0)
                  Expanded(
                    flex: (proteinPercent * 1000).round(),
                    child: Container(
                      height: 16,
                      color: const Color(0xFF4ECDC4),
                    ),
                  ),
                if (carbsPercent > 0)
                  Expanded(
                    flex: (carbsPercent * 1000).round(),
                    child: Container(
                      height: 16,
                      color: const Color(0xFFFFD93D),
                    ),
                  ),
                if (fatPercent > 0)
                  Expanded(
                    flex: (fatPercent * 1000).round(),
                    child: Container(
                      height: 16,
                      color: const Color(0xFFFF6B6B),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _buildMacroLabel(
                  '💪 Protein', '${protein.round()}g', const Color(0xFF4ECDC4)),
              _buildMacroLabel(
                  '🌾 Carbs', '${carbs.round()}g', const Color(0xFFFFD93D)),
              _buildMacroLabel(
                  '🥑 Fat', '${fat.round()}g', const Color(0xFFFF6B6B)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildMacroLabel(String label, String value, Color color) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 12,
              height: 12,
              decoration: BoxDecoration(
                color: color,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(fontSize: 12, color: Colors.grey[600]),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          value,
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
        ),
      ],
    );
  }

  Widget _buildHealthMonitoringCard() {
    // Get status from latest risk assessment
    final severity = latestRiskAssessment?.severityLevel ?? 'Unknown';
    final Color statusColor;
    final String statusText;

    switch (severity) {
      case 'Low':
        statusColor = const Color(0xFF4CAF50); // Green
        statusText = 'Status: Stable';
        break;
      case 'Medium':
        statusColor = const Color(0xFFFF9800); // Orange
        statusText = 'Risk Level: Moderate';
        break;
      case 'High':
        statusColor = const Color(0xFFFF5722); // Deep Orange
        statusText = 'Risk Level: High';
        break;
      case 'Critical':
        statusColor = const Color(0xFFF44336); // Red
        statusText = 'Risk Level: CRITICAL';
        break;
      default:
        statusColor = Colors.grey;
        statusText = 'No data available';
    }

    final lastUpdated = latestVitals != null
        ? ' · ${_formatTimeAgo(DateTime.parse(latestVitals!.timestamp))}'
        : '';

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFFE91E63), Color(0xFFF06292)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFFE91E63).withOpacity(0.3),
            blurRadius: 20,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.2),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.monitor_heart_rounded,
                  color: Colors.white,
                  size: 28,
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Health Monitoring',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'AI-based health risk & vitals tracking$lastUpdated',
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.2),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: statusColor,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  statusText,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: () async {
                await Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (context) => const HealthMonitoringDashboard(),
                  ),
                );
                // Reload data after returning
                _loadData();
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: const Color(0xFFE91E63),
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                elevation: 0,
              ),
              child: const Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    'View Health Dashboard',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  SizedBox(width: 8),
                  Icon(Icons.arrow_forward_rounded, size: 18),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _formatTimeAgo(DateTime dateTime) {
    final now = DateTime.now();
    final difference = now.difference(dateTime);

    if (difference.inMinutes < 1) {
      return 'just now';
    } else if (difference.inMinutes < 60) {
      return '${difference.inMinutes}m ago';
    } else if (difference.inHours < 24) {
      return '${difference.inHours}h ago';
    } else {
      return '${difference.inDays}d ago';
    }
  }
}

Widget _buildFeatureCard({
  required IconData icon,
  required String title,
  required String description,
  required List<Color> gradient,
}) {
  return Container(
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      boxShadow: [
        BoxShadow(
          color: Colors.black.withOpacity(0.04),
          blurRadius: 10,
          offset: const Offset(0, 4),
        ),
      ],
    ),
    child: Row(
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            gradient: LinearGradient(colors: gradient),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(icon, color: Colors.white, size: 28),
        ),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF1A1A1A),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                description,
                style: TextStyle(
                  fontSize: 13,
                  color: Colors.grey[600],
                  height: 1.4,
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

// --- Beautiful Scan Page ---
class ScanPage extends StatefulWidget {
  const ScanPage({super.key});

  @override
  State<ScanPage> createState() => _ScanPageState();
}

class _ScanPageState extends State<ScanPage> {
  final ImagePicker _picker = ImagePicker();
  XFile? _imageFile;
  bool _isProcessing = false;
  List<FoodResult> _results = [];
  String _errorMessage = '';
  DateTime? _lastScanTime;
  bool _isScanning = false;

  Future<void> _takePicture() async {
    _resetState();
    try {
      final XFile? photo =
          await _picker.pickImage(source: ImageSource.camera, imageQuality: 85);
      if (photo != null) {
        setState(() => _imageFile = photo);
        await _processImageOnline(photo.path);
      }
    } catch (e) {
      setState(() => _errorMessage = "Could not access camera.");
    }
  }

  Future<void> _saveMealToLog(FoodResult food) async {
    final mealType = await _showMealTypeDialog();
    if (mealType == null) return;

    // Parse nutrition values
    double calories =
        double.tryParse(food.calories.replaceAll(RegExp(r'[^0-9.]'), '')) ?? 0;
    double protein = double.tryParse(
            food.protein?.replaceAll(RegExp(r'[^0-9.]'), '') ?? '0') ??
        0;
    double fat =
        double.tryParse(food.fat?.replaceAll(RegExp(r'[^0-9.]'), '') ?? '0') ??
            0;
    double carbs = double.tryParse(
            food.carbs?.replaceAll(RegExp(r'[^0-9.]'), '') ?? '0') ??
        0;

    final meal = {
      'name': food.name,
      'calories': calories,
      'protein': protein,
      'fat': fat,
      'carbs': carbs,
      'date': DateFormat('yyyy-MM-dd').format(DateTime.now()),
      'meal_type': mealType,
      'portion_size': 100.0, // Default portion size
    };

    await DatabaseHelper.instance.insertMeal(meal);

    // Level 7: Update meal streak
    await DatabaseHelper.instance.updateStreak('meal');

    if (mounted) {
      // Level 3: Enhanced success animation with modern design
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Container(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.3),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.check_circle_rounded,
                    color: Colors.white,
                    size: 24,
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(
                        'Meal Saved Successfully! 🎉',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 15,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '${food.name} added to $mealType',
                        style: const TextStyle(
                          fontSize: 13,
                          color: Colors.white70,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          backgroundColor: const Color(0xFF00897B),
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          margin: const EdgeInsets.all(16),
          elevation: 8,
          duration: const Duration(seconds: 3),
        ),
      );
    }
  }

  Future<String?> _showMealTypeDialog() async {
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Select Meal Type'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: ['Breakfast', 'Lunch', 'Dinner', 'Snack'].map((type) {
            return ListTile(
              title: Text(type),
              leading: Icon(_getMealIcon(type), color: const Color(0xFF00897B)),
              onTap: () => Navigator.pop(context, type),
            );
          }).toList(),
        ),
      ),
    );
  }

  IconData _getMealIcon(String mealType) {
    switch (mealType) {
      case 'Breakfast':
        return Icons.breakfast_dining_rounded;
      case 'Lunch':
        return Icons.lunch_dining_rounded;
      case 'Dinner':
        return Icons.dinner_dining_rounded;
      case 'Snack':
        return Icons.fastfood_rounded;
      default:
        return Icons.restaurant_rounded;
    }
  }

  Future<void> _pickFromGallery() async {
    _resetState();
    try {
      final XFile? image = await _picker.pickImage(
          source: ImageSource.gallery, imageQuality: 85);
      if (image != null) {
        setState(() => _imageFile = image);
        await _processImageOnline(image.path);
      }
    } catch (e) {
      setState(() => _errorMessage = "Could not access gallery.");
    }
  }

  void _resetState() {
    setState(() {
      _imageFile = null;
      _isProcessing = false;
      _results = [];
      _errorMessage = '';
    });
  }

  Future<Uint8List> _compressImage(String imagePath) async {
    try {
      File imageFile = File(imagePath);
      Uint8List imageBytes = await imageFile.readAsBytes();
      img.Image? originalImage = img.decodeImage(imageBytes);

      if (originalImage == null) throw Exception('Could not decode image');

      // Resize to max 512x512 for rate-limit protection
      int maxDimension = 512;
      int newWidth = originalImage.width;
      int newHeight = originalImage.height;

      if (originalImage.width > maxDimension ||
          originalImage.height > maxDimension) {
        if (originalImage.width > originalImage.height) {
          newWidth = maxDimension;
          newHeight =
              ((originalImage.height * maxDimension) / originalImage.width)
                  .round();
        } else {
          newHeight = maxDimension;
          newWidth =
              ((originalImage.width * maxDimension) / originalImage.height)
                  .round();
        }
        originalImage =
            img.copyResize(originalImage, width: newWidth, height: newHeight);
      }

      // Use 60% quality for smaller file size
      final compressed =
          Uint8List.fromList(img.encodeJpg(originalImage, quality: 60));
      print(
          '📦 Image compressed: ${(compressed.length / 1024).toStringAsFixed(1)}KB (${newWidth}x${newHeight})');
      return compressed;
    } catch (e) {
      return await File(imagePath).readAsBytes();
    }
  }

  // Helper method to filter generic/unhelpful food terms
  // Removed _isGenericTerm - no longer needed with Gemini Vision

  // Removed _translateFoodName - no longer needed with Gemini Vision

  // Use Gemini Vision API for food detection and nutrition analysis
  Future<void> _processImageOnline(String imagePath) async {
    if (geminiApiKey.isEmpty) {
      setState(() {
        _errorMessage =
            '⚠️ Gemini API Key not configured.\n\nPlease check your .env file.';
        _isProcessing = false;
      });
      return;
    }

    // Cooldown check - 60 seconds between scans
    if (_lastScanTime != null) {
      final elapsed = DateTime.now().difference(_lastScanTime!);
      if (elapsed.inSeconds < 60) {
        final remaining = 60 - elapsed.inSeconds;
        setState(() {
          _errorMessage =
              '⏱️ Please wait ${remaining}s before scanning again\n\n' +
                  'This helps avoid rate limits.';
          _isProcessing = false;
        });
        return;
      }
    }

    // Scan lock - prevent multiple simultaneous scans
    if (_isScanning) {
      return;
    }

    setState(() {
      _isScanning = true;
      _isProcessing = true;
      _errorMessage = '';
      _results = [];
      _lastScanTime = DateTime.now();
    });

    print('🔵 FOOD SCAN API CALL #${DateTime.now().millisecondsSinceEpoch}');

    try {
      // Compress and resize image to 512x512 JPEG at 60% quality
      Uint8List compressedImage = await _compressImage(imagePath);
      String base64Image = base64Encode(compressedImage);

      // Prepare Gemini Vision API request (using gemini-2.5-flash for food detection)
      final uri = Uri.parse(
          'https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent?key=$geminiApiKey');

      final requestBody = {
        'contents': [
          {
            'parts': [
              {
                'text': 'Analyze this food image carefully.\n\n'
                    'Your task is to identify every visible food item and provide accurate nutrition information.\n\n'
                    '1. Identify EVERY food item visible in the image.\n'
                    '2. Estimate portion size for each item (in grams).\n'
                    '3. For each food item, provide the following detailed nutrition values:\n'
                    '   - Calories (kcal)\n'
                    '   - Protein (g)\n'
                    '   - Total Carbs (g)\n'
                    '   - Net Carbs (g)  // Net Carbs = Total Carbs - Fiber\n'
                    '   - Fat (g)\n'
                    '   - Fiber (g)\n'
                    '   - Sugar (g)\n'
                    '   - Saturated Fat (g)\n'
                    '4. If the portion seems close to a standard cooked serving, use standard USDA nutrition values.\n'
                    '5. If the portion appears larger or smaller, adjust the values proportionally based on the estimated grams.\n'
                    '6. Only list foods that actually appear in the image.\n'
                    '7. After listing all food items, provide on separate lines:\n'
                    '   Line 1: "Total Calories: [number] kcal" (sum of all food items)\n'
                    '   Line 2: "Summary: [brief description of the meal]"\n'
                    '8. Return the final result in a clean, structured text format.\n\n'
                    'Example format:\n'
                    '1. Chicken Breast\n'
                    '   Portion: 150g\n'
                    '   Calories: 250 kcal\n'
                    '   Protein: 45g\n'
                    '   ...\n\n'
                    '2. Brown Rice\n'
                    '   ...\n\n'
                    'Total Calories: 650 kcal\n'
                    'Summary: A balanced meal with grilled chicken, brown rice, and vegetables.'
              },
              {
                'inline_data': {'mime_type': 'image/jpeg', 'data': base64Image}
              }
            ]
          }
        ],
        'generationConfig': {
          'maxOutputTokens': 8000,
        }
      };

      print('🤖 Sending image to Gemini 2.5 Flash Vision API...');

      final response = await http
          .post(
            uri,
            headers: {'Content-Type': 'application/json'},
            body: json.encode(requestBody),
          )
          .timeout(const Duration(seconds: 60));

      print('📊 Gemini Response Status: ${response.statusCode}');
      print(
          '📦 Request Size: ${(base64Image.length / 1024).toStringAsFixed(1)}KB');

      if (response.statusCode == 200) {
        final responseData = json.decode(response.body);
        print('✅ Gemini Response received');

        if (responseData['candidates'] != null &&
            responseData['candidates'].isNotEmpty) {
          final content = responseData['candidates'][0]['content'];
          if (content != null &&
              content['parts'] != null &&
              content['parts'].isNotEmpty) {
            final analysisText = content['parts'][0]['text'] ?? '';

            if (analysisText.isEmpty) {
              setState(() {
                _errorMessage =
                    '⚠️ Gemini returned empty response. Please try again.';
                _isProcessing = false;
              });
              return;
            }

            print('📝 Analysis Text:\n$analysisText');

            // Parse the Gemini response and extract food items
            List<FoodResult> parsedResults = _parseGeminiResponse(analysisText);

            if (parsedResults.isEmpty) {
              setState(() {
                _errorMessage =
                    '⚠️ Could not detect any food items in the image.\n\n'
                    '💡 Tips:\n'
                    '• Ensure good lighting\n'
                    '• Get closer to the food\n'
                    '• Avoid cluttered backgrounds';
                _isProcessing = false;
              });
              return;
            }

            setState(() {
              _results = parsedResults;
              _isProcessing = false;
              _isScanning = false;
            });

            print('✅ Successfully detected ${parsedResults.length} food items');
          } else {
            setState(() {
              _errorMessage = '⚠️ Unexpected response format from Gemini.';
              _isProcessing = false;
              _isScanning = false;
            });
          }
        } else {
          setState(() {
            _errorMessage = '⚠️ No analysis returned from Gemini.';
            _isProcessing = false;
            _isScanning = false;
          });
        }
      } else if (response.statusCode == 429) {
        // Rate limit exceeded - NO RETRY
        setState(() {
          _errorMessage = '⏱️ Rate limit exceeded.\n\n'
              'Please wait 60 seconds and try again.\n\n'
              '💡 The app now uses optimized images to reduce rate limits.';
          _isProcessing = false;
          _isScanning = false;
        });
        print('❌ 429 Rate Limit Exceeded - No retry');
      } else if (response.statusCode == 503) {
        // Service temporarily unavailable - NO RETRY
        setState(() {
          _errorMessage =
              '🔄 Server temporarily busy.\n\nPlease try again in a moment.';
          _isProcessing = false;
          _isScanning = false;
        });
        print('❌ 503 Server Overload - No retry');
      } else {
        final errorBody = json.decode(response.body);
        print('❌ Error: ${response.statusCode} - $errorBody');
        setState(() {
          _errorMessage =
              '❌ Error: ${response.statusCode}\n${errorBody['error']?['message'] ?? 'Unknown error'}';
          _isProcessing = false;
          _isScanning = false;
        });
      }
    } on TimeoutException catch (_) {
      setState(() {
        _errorMessage =
            '⏱️ Request timed out. Please check your internet connection.';
        _isProcessing = false;
        _isScanning = false;
      });
    } catch (e) {
      print('❌ Exception: $e');
      setState(() {
        _errorMessage = '❌ Failed to analyze image.\n\nError: $e';
        _isProcessing = false;
        _isScanning = false;
      });
    }
  }

  // Parse Gemini's text response into structured food results
  List<FoodResult> _parseGeminiResponse(String analysisText) {
    List<FoodResult> results = [];

    // Split by lines and look for food items
    List<String> lines = analysisText.split('\n');

    String? currentFoodName;
    String? calories;
    String? protein;
    String? carbs;
    String? netCarbs;
    String? fat;
    String? fiber;
    String? sugar;
    String? saturatedFat;
    String? portionSize;
    String mealSummary = '';
    String totalCalories = '';

    for (String line in lines) {
      line = line.trim();
      if (line.isEmpty) continue;

      // Look for patterns indicating food items (e.g., "1.", "Item:", "**Food**", etc.)
      if (RegExp(r'^\d+[\.\)]\s*\*?\*?([A-Z][a-zA-Z\s]+)', caseSensitive: true)
              .hasMatch(line) ||
          line.startsWith('**') ||
          line.startsWith('Item:') ||
          line.startsWith('Food:')) {
        // Save previous item if exists
        if (currentFoodName != null) {
          results.add(FoodResult(
            name: currentFoodName,
            calories: calories ?? 'N/A',
            protein: protein ?? 'N/A',
            carbs: carbs ?? 'N/A',
            netCarbs: netCarbs,
            fat: fat ?? 'N/A',
            fiber: fiber,
            sugar: sugar,
            saturatedFat: saturatedFat,
            portionSize: portionSize,
          ));
        }

        // Extract new food name
        currentFoodName = line
            .replaceAll(RegExp(r'^\d+[\.\)]\s*'), '')
            .replaceAll('**', '')
            .replaceAll('Item:', '')
            .replaceAll('Food:', '')
            .replaceAll(':', '')
            .trim();

        // Reset nutrition values
        calories = null;
        protein = null;
        carbs = null;
        netCarbs = null;
        fat = null;
        fiber = null;
        sugar = null;
        saturatedFat = null;
        portionSize = null;
      }

      // Extract nutrition info
      String lowerLine = line.toLowerCase();

      // Portion size
      if (lowerLine.contains('portion') ||
          lowerLine.contains('grams') ||
          lowerLine.contains('serving')) {
        RegExp portionRegex =
            RegExp(r'(\d+)\s*(g|grams)', caseSensitive: false);
        Match? match = portionRegex.firstMatch(line);
        if (match != null) {
          portionSize = '${match.group(1)}g';
        }
      }

      // Calories
      if (lowerLine.contains('calor') &&
          (lowerLine.contains('kcal') || lowerLine.contains('cal'))) {
        RegExp calRegex = RegExp(r'(\d+)\s*(kcal|cal)', caseSensitive: false);
        Match? match = calRegex.firstMatch(line);
        if (match != null) {
          calories = '${match.group(1)} kcal';
        }
      }

      // Protein
      if (lowerLine.contains('protein')) {
        RegExp proteinRegex = RegExp(r'(\d+\.?\d*)\s*g', caseSensitive: false);
        Match? match = proteinRegex.firstMatch(line);
        if (match != null) {
          protein = '${match.group(1)} g';
        }
      }

      // Total Carbs
      if (lowerLine.contains('total carb')) {
        RegExp carbRegex = RegExp(r'(\d+\.?\d*)\s*g', caseSensitive: false);
        Match? match = carbRegex.firstMatch(line);
        if (match != null) {
          carbs = '${match.group(1)} g';
        }
      } else if (lowerLine.contains('carb') && !lowerLine.contains('net')) {
        RegExp carbRegex = RegExp(r'(\d+\.?\d*)\s*g', caseSensitive: false);
        Match? match = carbRegex.firstMatch(line);
        if (match != null && carbs == null) {
          carbs = '${match.group(1)} g';
        }
      }

      // Net Carbs
      if (lowerLine.contains('net carb')) {
        RegExp netCarbRegex = RegExp(r'(\d+\.?\d*)\s*g', caseSensitive: false);
        Match? match = netCarbRegex.firstMatch(line);
        if (match != null) {
          netCarbs = '${match.group(1)} g';
        }
      }

      // Fat
      if (lowerLine.contains('fat') && !lowerLine.contains('saturated')) {
        RegExp fatRegex = RegExp(r'(\d+\.?\d*)\s*g', caseSensitive: false);
        Match? match = fatRegex.firstMatch(line);
        if (match != null && fat == null) {
          fat = '${match.group(1)} g';
        }
      }

      // Saturated Fat
      if (lowerLine.contains('saturated')) {
        RegExp satFatRegex = RegExp(r'(\d+\.?\d*)\s*g', caseSensitive: false);
        Match? match = satFatRegex.firstMatch(line);
        if (match != null) {
          saturatedFat = '${match.group(1)} g';
        }
      }

      // Fiber
      if (lowerLine.contains('fiber')) {
        RegExp fiberRegex = RegExp(r'(\d+\.?\d*)\s*g', caseSensitive: false);
        Match? match = fiberRegex.firstMatch(line);
        if (match != null) {
          fiber = '${match.group(1)} g';
        }
      }

      // Sugar
      if (lowerLine.contains('sugar')) {
        RegExp sugarRegex = RegExp(r'(\d+\.?\d*)\s*g', caseSensitive: false);
        Match? match = sugarRegex.firstMatch(line);
        if (match != null) {
          sugar = '${match.group(1)} g';
        }
      }

      // Total Calories for the entire plate
      if (lowerLine.contains('total calories') ||
          (lowerLine.contains('total') && lowerLine.contains('plate')) ||
          (lowerLine.contains('total') && lowerLine.contains('kcal'))) {
        RegExp totalCalRegex =
            RegExp(r'(\d+)\s*(kcal|cal)', caseSensitive: false);
        Match? match = totalCalRegex.firstMatch(line);
        if (match != null) {
          totalCalories = '${match.group(1)} kcal';
          print('🔢 Found Total Calories: $totalCalories');
        }
      }

      // Meal Summary - look for various patterns
      if (lowerLine.contains('summary:') ||
          lowerLine.contains('meal summary:') ||
          lowerLine.contains('meal:') ||
          lowerLine.startsWith('summary') ||
          (lowerLine.contains('this') && lowerLine.contains('meal'))) {
        // Capture the summary text after the keyword
        String summaryText = line
            .replaceAll(
                RegExp(r'^(summary|meal summary|meal)[\s:]*',
                    caseSensitive: false),
                '')
            .trim();
        if (summaryText.isNotEmpty && summaryText.length > 10) {
          mealSummary = summaryText;
          print('📝 Found Meal Summary: $mealSummary');
        }
      }
    }

    print(
        '🎯 Parsing complete. Total Calories: $totalCalories, Summary: ${mealSummary.isEmpty ? "NOT FOUND" : "FOUND"}');

    // Add last item
    if (currentFoodName != null) {
      results.add(FoodResult(
        name: currentFoodName,
        calories: calories ?? 'N/A',
        protein: protein ?? 'N/A',
        carbs: carbs ?? 'N/A',
        netCarbs: netCarbs,
        fat: fat ?? 'N/A',
        fiber: fiber,
        sugar: sugar,
        saturatedFat: saturatedFat,
        portionSize: portionSize,
      ));
    }

    // Add meal summary as a separate card if we have summary info
    if (mealSummary.isNotEmpty || totalCalories.isNotEmpty) {
      String summaryDetails = '';
      if (totalCalories.isNotEmpty) {
        summaryDetails += 'Total Calories: $totalCalories\n';
      }
      if (mealSummary.isNotEmpty) {
        summaryDetails += mealSummary;
      }

      results.add(FoodResult(
        name: '📊 Meal Summary',
        calories: totalCalories.isNotEmpty ? totalCalories : 'N/A',
        details: summaryDetails.trim(),
      ));
    }

    return results;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Scan Food'),
        flexibleSpace: Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [
                const Color(0xFF00897B).withOpacity(0.05),
                Colors.transparent
              ],
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
            ),
          ),
        ),
      ),
      body: SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        child: Padding(
          padding: const EdgeInsets.all(20.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Image Display
              Container(
                height: 280,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(20),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withOpacity(0.08),
                      blurRadius: 20,
                      offset: const Offset(0, 10),
                    ),
                  ],
                  image: _imageFile != null
                      ? DecorationImage(
                          image: FileImage(File(_imageFile!.path)),
                          fit: BoxFit.cover)
                      : null,
                ),
                child: _imageFile == null
                    ? Center(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.image_search_rounded,
                                size: 80, color: Colors.grey.shade300),
                            const SizedBox(height: 16),
                            Text(
                              'No image selected',
                              style: TextStyle(
                                  fontSize: 16,
                                  color: Colors.grey.shade500,
                                  fontWeight: FontWeight.w500),
                            ),
                          ],
                        ),
                      )
                    : null,
              ),
              const SizedBox(height: 24),

              // Action Buttons
              Row(
                children: [
                  Expanded(
                    child: _buildScanButton(
                      icon: Icons.camera_alt_rounded,
                      label: 'Camera',
                      gradient: [
                        const Color(0xFFFF6B6B),
                        const Color(0xFFFF8E53)
                      ],
                      onPressed: _isProcessing ? null : _takePicture,
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: _buildScanButton(
                      icon: Icons.photo_library_rounded,
                      label: 'Gallery',
                      gradient: [
                        const Color(0xFF4ECDC4),
                        const Color(0xFF44A08D)
                      ],
                      onPressed: _isProcessing ? null : _pickFromGallery,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 24),

              // Processing Indicator
              if (_isProcessing)
                Container(
                  padding: const EdgeInsets.all(24),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Column(
                    children: [
                      const CircularProgressIndicator(strokeWidth: 3),
                      const SizedBox(height: 16),
                      Text(
                        'Analyzing your food...',
                        style: TextStyle(
                            fontSize: 16,
                            color: Colors.grey[700],
                            fontWeight: FontWeight.w500),
                      ),
                    ],
                  ),
                ),

              // Error Message
              if (_errorMessage.isNotEmpty && !_isProcessing)
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: Colors.red.shade50,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: Colors.red.shade200, width: 1),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.error_outline_rounded,
                          color: Colors.red.shade700, size: 24),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          _errorMessage,
                          style: TextStyle(
                              fontSize: 14,
                              color: Colors.red.shade900,
                              height: 1.5),
                        ),
                      ),
                    ],
                  ),
                ),

              // Results Display
              if (_results.isNotEmpty && !_isProcessing)
                ..._results.map((result) => _buildResultCard(result)).toList(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildScanButton({
    required IconData icon,
    required String label,
    required List<Color> gradient,
    required VoidCallback? onPressed,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 18),
          decoration: BoxDecoration(
            gradient:
                onPressed != null ? LinearGradient(colors: gradient) : null,
            color: onPressed == null ? Colors.grey.shade300 : null,
            borderRadius: BorderRadius.circular(16),
            boxShadow: onPressed != null
                ? [
                    BoxShadow(
                        color: gradient[0].withOpacity(0.3),
                        blurRadius: 12,
                        offset: const Offset(0, 6))
                  ]
                : null,
          ),
          child: Column(
            children: [
              Icon(icon, color: Colors.white, size: 32),
              const SizedBox(height: 8),
              Text(
                label,
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w600),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildResultCard(FoodResult result) {
    // Level 3: Enhanced card design with gradient accent
    return Container(
      margin: const EdgeInsets.only(top: 16),
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            Colors.white,
            const Color(0xFF00897B).withOpacity(0.02),
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: const Color(0xFF00897B).withOpacity(0.15),
          width: 1.5,
        ),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF00897B).withOpacity(0.1),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0xFF00897B), Color(0xFF4ECDC4)],
                  ),
                  borderRadius: BorderRadius.circular(12),
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFF00897B).withOpacity(0.3),
                      blurRadius: 10,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: const Icon(Icons.restaurant_rounded,
                    color: Colors.white, size: 26),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      result.name,
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF1A1A1A),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Nutritional Information',
                      style: TextStyle(
                        fontSize: 12,
                        color: Colors.grey[600],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          // Check if this is a meal summary card (has details but minimal nutrition data)
          if (result.details != null && result.details!.isNotEmpty) ...[
            // This is a meal summary card - show calories and details only
            _buildNutritionItem(Icons.local_fire_department_rounded,
                'Total Calories', result.calories, const Color(0xFFFF6B6B)),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                  color: const Color(0xFF00897B).withOpacity(0.1),
                  borderRadius: BorderRadius.circular(12)),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.description_rounded,
                      color: const Color(0xFF00897B), size: 20),
                  const SizedBox(width: 12),
                  Expanded(
                      child: Text(result.details!,
                          style: const TextStyle(
                              fontSize: 14,
                              color: Color(0xFF004D40),
                              height: 1.5))),
                ],
              ),
            ),
          ] else if (result.calories != 'N/A' &&
              result.calories != 'Error') ...[
            // Primary Nutrition Info
            _buildNutritionItem(Icons.local_fire_department_rounded, 'Calories',
                result.calories, const Color(0xFFFF6B6B)),
            const SizedBox(height: 12),
            if (result.portionSize != null && result.portionSize != 'N/A')
              _buildNutritionItem(Icons.scale_rounded, 'Portion Size',
                  result.portionSize!, const Color(0xFF9C27B0)),
            if (result.portionSize != null && result.portionSize != 'N/A')
              const SizedBox(height: 12),

            // Macronutrients
            _buildNutritionItem(Icons.fitness_center_rounded, 'Protein',
                result.protein ?? 'N/A', const Color(0xFF4ECDC4)),
            const SizedBox(height: 12),
            _buildNutritionItem(Icons.water_drop_rounded, 'Fat',
                result.fat ?? 'N/A', const Color(0xFFFFB75E)),
            const SizedBox(height: 12),
            if (result.saturatedFat != null && result.saturatedFat != 'N/A')
              _buildNutritionItem(Icons.water_drop_outlined, 'Saturated Fat',
                  result.saturatedFat!, const Color(0xFFFF8A65)),
            if (result.saturatedFat != null && result.saturatedFat != 'N/A')
              const SizedBox(height: 12),

            // Carbohydrates
            _buildNutritionItem(Icons.grain_rounded, 'Total Carbs',
                result.carbs ?? 'N/A', const Color(0xFF667EEA)),
            const SizedBox(height: 12),
            if (result.netCarbs != null && result.netCarbs != 'N/A')
              _buildNutritionItem(Icons.restaurant_rounded, 'Net Carbs',
                  result.netCarbs!, const Color(0xFF5C6BC0)),
            if (result.netCarbs != null && result.netCarbs != 'N/A')
              const SizedBox(height: 12),
            if (result.fiber != null && result.fiber != 'N/A')
              _buildNutritionItem(Icons.eco_rounded, 'Fiber', result.fiber!,
                  const Color(0xFF66BB6A)),
            if (result.fiber != null && result.fiber != 'N/A')
              const SizedBox(height: 12),
            if (result.sugar != null && result.sugar != 'N/A')
              _buildNutritionItem(Icons.cookie_rounded, 'Sugar', result.sugar!,
                  const Color(0xFFFF4081)),
            if (result.sugar != null && result.sugar != 'N/A')
              const SizedBox(height: 12),

            const SizedBox(height: 4),
            // ADD SAVE BUTTON
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: () => _saveMealToLog(result),
                icon: const Icon(Icons.add_circle_outline),
                label: const Text('Save to Meal Log'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF00897B),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ),
          ] else ...[
            // Show error if nutrition data is missing
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                  color: Colors.orange.shade50,
                  borderRadius: BorderRadius.circular(12)),
              child: Row(
                children: [
                  Icon(Icons.warning_amber_rounded,
                      color: Colors.orange.shade700, size: 20),
                  const SizedBox(width: 12),
                  Expanded(
                      child: Text('Could not fetch complete nutrition details.',
                          style: TextStyle(
                              fontSize: 14, color: Colors.orange.shade900))),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildNutritionItem(
      IconData icon, String label, String value, Color color) {
    return Row(
      children: [
        Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: color.withOpacity(0.1),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(icon, color: color, size: 20),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(label,
              style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: Colors.grey[700])),
        ),
        Text(value,
            style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: Color(0xFF1A1A1A))),
      ],
    );
  }
}

// --- Food Result Class ---
class FoodResult {
  final String name;
  final String calories;
  final String? protein;
  final String? fat;
  final String? carbs;
  final String? fiber;
  final String? sugar;
  final String? saturatedFat;
  final String? netCarbs;
  final String? portionSize;
  final String? details;

  FoodResult({
    required this.name,
    required this.calories,
    this.protein,
    this.fat,
    this.carbs,
    this.fiber,
    this.sugar,
    this.saturatedFat,
    this.netCarbs,
    this.portionSize,
    this.details,
  });

  factory FoodResult.fromJson(String foodName, Map<String, dynamic> json) {
    String cals = 'N/A';
    String prot = 'N/A';
    String fatTotal = 'N/A';
    String carbsNet = 'N/A';

    try {
      final nutrients = json['totalNutrients'] as Map<String, dynamic>? ?? {};

      if (nutrients.containsKey('ENERC_KCAL')) {
        final qty = (nutrients['ENERC_KCAL']['quantity'] as num?)?.round();
        if (qty != null) cals = '$qty kcal';
      }

      if (nutrients.containsKey('PROCNT')) {
        final qty =
            (nutrients['PROCNT']['quantity'] as num?)?.toStringAsFixed(1);
        if (qty != null) prot = '$qty g';
      }

      if (nutrients.containsKey('FAT')) {
        final qty = (nutrients['FAT']['quantity'] as num?)?.toStringAsFixed(1);
        if (qty != null) fatTotal = '$qty g';
      }

      double totalCarbsQty = 0.0;
      if (nutrients.containsKey('CHOCDF')) {
        totalCarbsQty =
            (nutrients['CHOCDF']['quantity'] as num?)?.toDouble() ?? 0.0;
      }
      double fiberQty = 0.0;
      if (nutrients.containsKey('FIBTG')) {
        fiberQty = (nutrients['FIBTG']['quantity'] as num?)?.toDouble() ?? 0.0;
      }
      double netCarbsValue = totalCarbsQty - fiberQty;
      if (netCarbsValue < 0) netCarbsValue = 0;
      carbsNet = '${netCarbsValue.toStringAsFixed(1)} g';
    } catch (e) {
      cals = 'Error';
    }

    return FoodResult(
        name: foodName,
        calories: cals,
        protein: prot,
        fat: fatTotal,
        carbs: carbsNet);
  }
}

// --- Beautiful Chat Page ---
class ChatPage extends StatefulWidget {
  const ChatPage({super.key});

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final TextEditingController _messageController = TextEditingController();
  final List<ChatMessage> _messages = [];
  final ScrollController _scrollController = ScrollController();
  bool _isLoading = false;
  DateTime? _lastMessageTime;
  UserProfile _userProfile = UserProfile();
  final TextEditingController _ipController = TextEditingController();
  bool _isConnected = false;
  AiProvider _selectedProvider = AiProvider.gemini; // Default to Gemini

  @override
  void initState() {
    super.initState();
    _loadUserProfile();
    _ipController.text =
        ollamaBaseUrl.replaceAll('http://', '').replaceAll(':11434', '');

    // Auto-select provider based on what's available
    if (geminiApiKey.isNotEmpty) {
      _selectedProvider = AiProvider.gemini;
      _isConnected = true; // Gemini doesn't need connection test
      _messages.add(ChatMessage(
        text: 'Hi! I\'m your AI Nutrition Coach 🤖\n\n'
            '✅ Ready to chat! No setup needed.\n'
            '💡 You can switch to Ollama (local) in settings if needed.\n\n'
            'Ask me anything about nutrition, meal planning, or health!',
        isUser: false,
      ));
    } else {
      _selectedProvider = AiProvider.ollama;
      _messages.add(ChatMessage(
        text: 'Hi! I\'m your AI Nutrition Coach 🤖\n\n'
            '📱 Setup Instructions:\n'
            '1️⃣ Ensure Ollama is running on your laptop\n'
            '2️⃣ Find your laptop\'s local IP address\n'
            '3️⃣ Enter it below and tap "Connect"\n'
            '4️⃣ Both devices must be on the same Wi-Fi\n\n'
            'Once connected, ask me anything about nutrition!',
        isUser: false,
      ));
    }
  }

  Future<void> _loadUserProfile() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final name = prefs.getString('name') ?? 'User';
      final goal = prefs.getString('goal') ?? 'Maintain health';
      final conditions = prefs.getStringList('healthConditions') ?? [];
      final preferences = prefs.getStringList('dietaryPreferences') ?? [];

      if (mounted) {
        setState(() {
          _userProfile = UserProfile(
              name: name,
              goal: goal,
              healthConditions: conditions,
              dietaryPreferences: preferences);
        });
      }
    } catch (e) {
      print('Error loading profile: $e');
    }
  }

  Future<void> _testConnection() async {
    setState(() => _isLoading = true);

    try {
      final response = await http
          .get(Uri.parse('$ollamaBaseUrl/api/tags'))
          .timeout(const Duration(seconds: 5));

      if (response.statusCode == 200) {
        setState(() {
          _isConnected = true;
          _isLoading = false;
        });
        _showSuccessDialog('Connected! 🎉',
            'Successfully connected to Ollama\n\nYou can now start chatting with your AI nutritionist!');
      } else {
        throw Exception('Server returned ${response.statusCode}');
      }
    } catch (e) {
      setState(() {
        _isConnected = false;
        _isLoading = false;
      });
      _showErrorDialog(
          'Connection Failed ❌',
          'Could not connect to Ollama\n\n'
              'Please verify:\n'
              '✓ Ollama is running on your laptop\n'
              '✓ The IP address is correct\n'
              '✓ Same Wi-Fi network\n'
              '✓ Firewall allows port 11434');
    }
  }

  void _sendMessage() {
    final text = _messageController.text.trim();
    if (text.isEmpty || _isLoading) return;

    // Cooldown check (30 seconds for Gemini to avoid rate limits)
    if (_lastMessageTime != null) {
      final elapsed = DateTime.now().difference(_lastMessageTime!);
      final cooldownSeconds = _selectedProvider == AiProvider.gemini ? 30 : 2;
      if (elapsed.inSeconds < cooldownSeconds) {
        final remaining = cooldownSeconds - elapsed.inSeconds;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
                '⏳ Please wait ${remaining}s before sending another message (Rate limit protection)'),
            duration: Duration(seconds: 3),
            backgroundColor: Colors.orange,
          ),
        );
        return;
      }
    }

    // Check connection only for Ollama
    if (_selectedProvider == AiProvider.ollama && !_isConnected) {
      _showErrorDialog('Not Connected',
          'Please connect to Ollama first or switch to Gemini!');
      return;
    }

    setState(() {
      _messages.add(ChatMessage(text: text, isUser: true));
      _isLoading = true;
      _lastMessageTime = DateTime.now();
    });

    _messageController.clear();
    _scrollToBottom();

    // Route to appropriate provider
    if (_selectedProvider == AiProvider.gemini) {
      _generateGeminiResponse(text);
    } else {
      _generateOllamaResponse(text);
    }
  }

  Future<void> _generateGeminiResponse(String userMessage) async {
    debugPrint(
        '💬 ==================== CHAT REQUEST START ====================');
    debugPrint('💬 Timestamp: ${DateTime.now()}');
    debugPrint('💬 User Message: $userMessage');
    debugPrint('💬 API Key Present: ${geminiApiKey.isNotEmpty}');
    debugPrint('💬 API Key Length: ${geminiApiKey.length}');
    if (geminiApiKey.isNotEmpty) {
      debugPrint(
          '💬 API Key Preview: ${geminiApiKey.substring(0, min(20, geminiApiKey.length))}...');
    }

    final systemPrompt =
        "You are a helpful nutrition assistant. Provide concise, accurate answers about nutrition, meal planning, and health.";

    try {
      final apiUrl =
          'https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:generateContent?key=$geminiApiKey';
      debugPrint(
          '💬 API URL (censored): ${apiUrl.replaceAll(geminiApiKey, "***KEY***")}');

      final requestBody = jsonEncode({
        'contents': [
          {
            'role': 'user',
            'parts': [
              {'text': '$systemPrompt\n\nUser: $userMessage'}
            ]
          }
        ],
        'generationConfig': {
          'temperature': 0.7,
          'maxOutputTokens': 2000,
        }
      });

      debugPrint('💬 Request Body Length: ${requestBody.length} bytes');
      debugPrint('💬 Sending HTTP POST...');

      final response = await http
          .post(
            Uri.parse(apiUrl),
            headers: {'Content-Type': 'application/json'},
            body: requestBody,
          )
          .timeout(const Duration(seconds: 30));

      debugPrint('💬 ✅ Got response!');
      debugPrint('💬 Status: ${response.statusCode}');
      debugPrint('💬 Body length: ${response.body.length}');
      debugPrint(
          '💬 Response: ${response.body.substring(0, min(500, response.body.length))}...');

      if (response.statusCode == 200) {
        final responseData = jsonDecode(response.body);
        final String? responseText =
            responseData['candidates']?[0]?['content']?['parts']?[0]?['text'];

        debugPrint('💬 ✅ SUCCESS!');
        debugPrint('💬 Text length: ${responseText?.length ?? 0}');

        if (responseText != null && responseText.isNotEmpty && mounted) {
          setState(() {
            _messages
                .add(ChatMessage(text: responseText.trim(), isUser: false));
          });
        } else {
          debugPrint('💬 ⚠️ Empty response!');
          throw Exception('Empty response from Gemini');
        }
      } else if (response.statusCode == 503) {
        debugPrint('💬 ❌ 503 - Server Overloaded');
        throw Exception(
            '🚫 Server Overloaded\n\nThe Gemini server is currently busy. Please try again in a few seconds.');
      } else if (response.statusCode == 429) {
        debugPrint('💬 ❌ 429 - RATE LIMIT!');
        debugPrint('💬 Body: ${response.body}');
        throw Exception(
            '❌ Rate Limit Exceeded\n\nGemini API rate limit reached. Please wait 15-60 seconds before sending more messages.\n\n💡 Tip: Gemini free tier has limits on requests per minute. Space out your messages to avoid this error.');
      } else {
        debugPrint('💬 ❌ HTTP ${response.statusCode}');
        debugPrint('💬 Error: ${response.body}');
        throw Exception('HTTP ${response.statusCode}: ${response.body}');
      }
    } on TimeoutException {
      debugPrint('💬 ❌ TIMEOUT!');
      if (mounted) {
        setState(() {
          _messages.add(ChatMessage(
            text: 'Request timed out. Please check your internet connection.',
            isUser: false,
            isError: true,
          ));
        });
      }
    } catch (e) {
      debugPrint('💬 ❌ EXCEPTION: $e');
      debugPrint('💬 Type: ${e.runtimeType}');
      if (mounted) {
        setState(() {
          _messages.add(ChatMessage(
            text: 'Failed to get response from Gemini.\n\n$e',
            isUser: false,
            isError: true,
          ));
        });
      }
    } finally {
      debugPrint(
          '💬 ==================== CHAT REQUEST END ====================');
      if (mounted) {
        setState(() => _isLoading = false);
        _scrollToBottom();
      }
    }
  }

  Future<void> _generateOllamaResponse(String userMessage) async {
    const modelName = 'gemma2:2b';

    final userName = _userProfile.name.isNotEmpty ? _userProfile.name : 'there';
    final systemPrompt =
        "You are a friendly, professional nutritionist specialized in Indian diets and health conditions. "
        "The user's name is $userName. Address the user by this name in your responses. "
        "You're advising $userName. Answer concisely and helpfully.\n\n"
        "User Profile:\n"
        "• Goal: ${_userProfile.goal}\n"
        "• Conditions: ${_userProfile.healthConditions.isEmpty ? 'None' : _userProfile.healthConditions.join(', ')}\n"
        "• Preferences: ${_userProfile.dietaryPreferences.isEmpty ? 'None' : _userProfile.dietaryPreferences.join(', ')}";

    final messages = [
      {'role': 'system', 'content': systemPrompt},
      {'role': 'user', 'content': userMessage}
    ];

    final requestBody = jsonEncode({
      'model': modelName,
      'messages': messages,
      'stream': false,
      'options': {'temperature': 0.7, 'num_ctx': 4096, 'num_predict': 512}
    });

    try {
      final response = await http
          .post(
            Uri.parse('$ollamaBaseUrl/api/chat'),
            headers: {
              'Content-Type': 'application/json',
              'Accept': 'application/json'
            },
            body: requestBody,
          )
          .timeout(const Duration(seconds: 90));

      if (response.statusCode == 200) {
        final responseData = jsonDecode(response.body);
        final String? responseText = responseData['message']?['content'];

        if (responseText != null && responseText.isNotEmpty && mounted) {
          setState(() {
            _messages
                .add(ChatMessage(text: responseText.trim(), isUser: false));
          });
        } else {
          throw Exception('Empty response from model');
        }
      } else {
        throw Exception('HTTP ${response.statusCode}');
      }
    } on TimeoutException {
      if (mounted) {
        setState(() {
          _messages.add(ChatMessage(
            text:
                'Request timed out (90s). This might be due to slow network or heavy system load. Try a simpler question!',
            isUser: false,
            isError: true,
          ));
        });
      }
    } on SocketException {
      if (mounted) {
        setState(() {
          _isConnected = false;
          _messages.add(ChatMessage(
            text:
                'Connection lost! Please check:\n• Ollama is still running\n• Same Wi-Fi network\n• Correct IP address',
            isUser: false,
            isError: true,
          ));
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _messages.add(ChatMessage(
            text:
                'Failed to get response.\n\nEnsure:\n• Ollama is running\n• Model downloaded (ollama pull gemma2:2b)\n• Firewall allows port 11434',
            isUser: false,
            isError: true,
          ));
        });
      }
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
        _scrollToBottom();
      }
    }
  }

  Future<void> _saveLocalIp(String ip) async {
    final ipv4Regex = RegExp(
        r'^((25[0-5]|2[0-4][0-9]|[01]?[0-9][0-9]?)\.){3}(25[0-5]|2[0-4][0-9]|[01]?[0-9][0-9]?)$');

    if (!ipv4Regex.hasMatch(ip)) {
      _showErrorDialog("Invalid IP Address",
          "Please enter a valid IPv4 address\n\nExample: 192.168.1.10");
      return;
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('ollamaIp', ip);

      setState(() {
        ollamaBaseUrl = 'http://$ip:11434';
        _isConnected = false;
      });

      await _testConnection();
    } catch (e) {
      _showErrorDialog("Error", "Failed to save IP address: $e");
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _showErrorDialog(String title, String message) {
    if (!mounted) return;
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Row(
          children: [
            const Icon(Icons.error_outline_rounded,
                color: Color(0xFFFF6B6B), size: 28),
            const SizedBox(width: 12),
            Expanded(child: Text(title, style: const TextStyle(fontSize: 18))),
          ],
        ),
        content: Text(message, style: const TextStyle(height: 1.5)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('OK',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
  }

  void _showSuccessDialog(String title, String message) {
    if (!mounted) return;
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Row(
          children: [
            const Icon(Icons.check_circle_rounded,
                color: Color(0xFF4ECDC4), size: 28),
            const SizedBox(width: 12),
            Expanded(child: Text(title, style: const TextStyle(fontSize: 18))),
          ],
        ),
        content: Text(message, style: const TextStyle(height: 1.5)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('OK',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _messageController.dispose();
    _scrollController.dispose();
    _ipController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'AI Nutrition Coach',
          style: TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: 20,
          ),
        ),
        centerTitle: true,
        backgroundColor: isDarkMode ? const Color(0xFF1E1E1E) : Colors.white,
        elevation: 1,
        shadowColor: Colors.black.withOpacity(0.1),
      ),
      backgroundColor:
          isDarkMode ? const Color(0xFF121212) : const Color(0xFFF8FAFB),
      body: Column(
        children: [
          // Messages
          Expanded(
            child: _messages.isEmpty
                ? Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(24),
                          decoration: BoxDecoration(
                            gradient: const LinearGradient(
                                colors: [Color(0xFF4ECDC4), Color(0xFF44A08D)]),
                            shape: BoxShape.circle,
                            boxShadow: [
                              BoxShadow(
                                color: const Color(0xFF4ECDC4).withOpacity(0.3),
                                blurRadius: 20,
                                offset: const Offset(0, 10),
                              ),
                            ],
                          ),
                          child: const Icon(Icons.chat_bubble_rounded,
                              size: 48, color: Colors.white),
                        ),
                        const SizedBox(height: 24),
                        const Text('Connect to start chatting!',
                            style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w600,
                                color: Color(0xFF1A1A1A))),
                      ],
                    ),
                  )
                : ListView.builder(
                    controller: _scrollController,
                    padding: const EdgeInsets.all(16),
                    itemCount: _messages.length + (_isLoading ? 1 : 0),
                    itemBuilder: (context, index) {
                      if (index < _messages.length) {
                        return ChatBubble(message: _messages[index]);
                      } else {
                        return const LoadingBubble();
                      }
                    },
                  ),
          ),

          // Input Area
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              boxShadow: [
                BoxShadow(
                    color: Colors.black.withOpacity(0.05),
                    blurRadius: 10,
                    offset: const Offset(0, -2))
              ],
            ),
            child: SafeArea(
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _messageController,
                      enabled: _isConnected && !_isLoading,
                      decoration: InputDecoration(
                        hintText: _isConnected
                            ? 'Ask about nutrition...'
                            : 'Connect first...',
                        border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(25)),
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 20, vertical: 12),
                        filled: true,
                        fillColor: _isConnected
                            ? const Color(0xFFF8FAFB)
                            : Colors.grey.shade100,
                      ),
                      maxLines: 4,
                      minLines: 1,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _sendMessage(),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Container(
                    decoration: BoxDecoration(
                      gradient: (_isLoading || !_isConnected)
                          ? null
                          : const LinearGradient(
                              colors: [Color(0xFF4ECDC4), Color(0xFF44A08D)]),
                      color: (_isLoading || !_isConnected)
                          ? Colors.grey.shade300
                          : null,
                      shape: BoxShape.circle,
                      boxShadow: (_isLoading || !_isConnected)
                          ? null
                          : [
                              BoxShadow(
                                color: const Color(0xFF4ECDC4).withOpacity(0.3),
                                blurRadius: 8,
                                offset: const Offset(0, 4),
                              ),
                            ],
                    ),
                    child: Material(
                      color: Colors.transparent,
                      child: InkWell(
                        onTap:
                            (_isLoading || !_isConnected) ? null : _sendMessage,
                        borderRadius: BorderRadius.circular(28),
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: _isLoading
                              ? const SizedBox(
                                  width: 24,
                                  height: 24,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2.5, color: Colors.white),
                                )
                              : const Icon(Icons.send_rounded,
                                  color: Colors.white, size: 24),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// --- Chat Message Class ---
class ChatMessage {
  final String text;
  final bool isUser;
  final bool isError;

  ChatMessage({required this.text, required this.isUser, this.isError = false});
}

// --- Chat Bubble ---
class ChatBubble extends StatelessWidget {
  final ChatMessage message;

  const ChatBubble({super.key, required this.message});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: AppSpacing.xl),
      child: Row(
        mainAxisAlignment:
            message.isUser ? MainAxisAlignment.end : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!message.isUser) ...[
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                gradient: message.isError
                    ? const LinearGradient(
                        colors: [Color(0xFFFF6B6B), Color(0xFFFF8E53)])
                    : LinearGradient(colors: AppColors.tealGradient),
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: AppColors.primaryTeal.withOpacity(0.3),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: Icon(
                message.isError
                    ? Icons.error_outline_rounded
                    : Icons.auto_awesome_rounded,
                color: Colors.white,
                size: 20,
              ),
            ),
            const SizedBox(width: AppSpacing.md),
          ],
          Flexible(
            child: Container(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.lg,
                vertical: AppSpacing.md,
              ),
              constraints: BoxConstraints(
                  maxWidth: MediaQuery.of(context).size.width * 0.75),
              decoration: BoxDecoration(
                gradient: message.isUser
                    ? LinearGradient(colors: AppColors.tealGradient)
                    : null,
                color: message.isUser
                    ? null
                    : (message.isError
                        ? const Color(0xFFFFEBEE)
                        : AppColors.cardLight),
                borderRadius: BorderRadius.only(
                  topLeft: Radius.circular(
                      message.isUser ? AppRadius.lg : AppRadius.sm),
                  topRight: Radius.circular(
                      message.isUser ? AppRadius.sm : AppRadius.lg),
                  bottomLeft: Radius.circular(AppRadius.lg),
                  bottomRight: Radius.circular(AppRadius.lg),
                ),
                boxShadow: [
                  BoxShadow(
                    color: message.isUser
                        ? AppColors.primaryTeal.withOpacity(0.25)
                        : Colors.black.withOpacity(0.06),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: message.isUser
                  ? SelectableText(
                      message.text,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        height: 1.6,
                        letterSpacing: 0.2,
                      ),
                    )
                  : MarkdownBody(
                      data: message.text,
                      selectable: true,
                      styleSheet: MarkdownStyleSheet(
                        p: TextStyle(
                          color: message.isError
                              ? const Color(0xFFC62828)
                              : AppColors.textPrimary,
                          fontSize: 15,
                          height: 1.6,
                          letterSpacing: 0.2,
                        ),
                        strong: TextStyle(
                          color: message.isError
                              ? const Color(0xFFC62828)
                              : AppColors.textPrimary,
                          fontWeight: FontWeight.bold,
                        ),
                        em: TextStyle(
                          color: message.isError
                              ? const Color(0xFFC62828)
                              : AppColors.textPrimary,
                          fontStyle: FontStyle.italic,
                        ),
                        listBullet: TextStyle(
                          color: message.isError
                              ? const Color(0xFFC62828)
                              : const Color(0xFF00897B),
                          fontSize: 15,
                        ),
                        code: TextStyle(
                          backgroundColor: Colors.grey[100],
                          color: const Color(0xFF00897B),
                          fontFamily: 'monospace',
                        ),
                      ),
                    ),
            ),
          ),
          if (message.isUser) ...[
            const SizedBox(width: 12),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: const BoxDecoration(
                color: Color(0xFFE0F2F1),
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.person_rounded,
                  color: Color(0xFF00897B), size: 20),
            ),
          ],
        ],
      ),
    );
  }
}

// --- Loading Bubble ---
class LoadingBubble extends StatelessWidget {
  const LoadingBubble({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                  colors: [Color(0xFF4ECDC4), Color(0xFF44A08D)]),
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.psychology_rounded,
                color: Colors.white, size: 20),
          ),
          const SizedBox(width: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(20),
              boxShadow: [
                BoxShadow(
                    color: Colors.black.withOpacity(0.05),
                    blurRadius: 10,
                    offset: const Offset(0, 4))
              ],
            ),
            child: const SizedBox(
              width: 40,
              height: 20,
              child: Center(
                child: SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: Color(0xFF4ECDC4)),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// --- LEVEL 5: ANIMATION HELPERS ---
class FadeInAnimation extends StatefulWidget {
  final Widget child;
  final Duration duration;
  final Duration delay;

  const FadeInAnimation({
    super.key,
    required this.child,
    this.duration = const Duration(milliseconds: 600),
    this.delay = Duration.zero,
  });

  @override
  State<FadeInAnimation> createState() => _FadeInAnimationState();
}

class _FadeInAnimationState extends State<FadeInAnimation>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _animation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(duration: widget.duration, vsync: this);
    _animation = CurvedAnimation(parent: _controller, curve: Curves.easeOut);

    Future.delayed(widget.delay, () {
      if (mounted) _controller.forward();
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _animation,
      child: widget.child,
    );
  }
}

class AnimatedProgressRing extends StatefulWidget {
  final double value;
  final double size;
  final List<Color> gradientColors;
  final double strokeWidth;
  final Widget? center;

  const AnimatedProgressRing({
    super.key,
    required this.value,
    this.size = 160,
    required this.gradientColors,
    this.strokeWidth = 12,
    this.center,
  });

  @override
  State<AnimatedProgressRing> createState() => _AnimatedProgressRingState();
}

class _AnimatedProgressRingState extends State<AnimatedProgressRing>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _animation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      duration: const Duration(milliseconds: 1200),
      vsync: this,
    );
    _animation = Tween<double>(begin: 0, end: widget.value).animate(
      CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic),
    );
    _controller.forward();
  }

  @override
  void didUpdateWidget(AnimatedProgressRing oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value) {
      _animation = Tween<double>(
        begin: _animation.value,
        end: widget.value,
      ).animate(
        CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic),
      );
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _animation,
      builder: (context, child) {
        return SizedBox(
          width: widget.size,
          height: widget.size,
          child: Stack(
            alignment: Alignment.center,
            children: [
              SizedBox(
                width: widget.size,
                height: widget.size,
                child: CircularProgressIndicator(
                  value: _animation.value,
                  strokeWidth: widget.strokeWidth,
                  backgroundColor: Colors.grey.shade200,
                  valueColor: AlwaysStoppedAnimation<Color>(
                    widget.gradientColors.first,
                  ),
                ),
              ),
              if (widget.center != null) widget.center!,
            ],
          ),
        );
      },
    );
  }
}

// --- Health Insights Page ---
class HealthInsightsPage extends StatefulWidget {
  const HealthInsightsPage({super.key});

  @override
  State<HealthInsightsPage> createState() => _HealthInsightsPageState();
}

class _HealthInsightsPageState extends State<HealthInsightsPage> {
  String userName = 'User';
  String userGoal = 'Maintain health';
  List<String> healthConditions = [];
  List<String> dietaryPreferences = [];
  double bmi = 0;
  String bmiStatus = 'N/A';
  String dailyCalorieTarget = '2000';
  Map<String, String> macroTargets = {
    'protein': '50g',
    'fat': '65g',
    'carbs': '300g'
  };
  List<String> insights = [];
  String weeklyAiInsight = '';
  bool isLoadingWeeklyInsight = false;
  String dailyConditionInsight = '';
  Map<String, double> todayNutrition = {
    'calories': 0,
    'protein': 0,
    'carbs': 0,
    'fat': 0
  };
  List<Map<String, dynamic>> last7DaysTrends = [];

  @override
  void initState() {
    super.initState();
    _loadUserData();
    _loadTodayNutrition();
    _load7DaysTrends();
    _generateWeeklyInsights();
  }

  Future<void> _loadUserData() async {
    final prefs = await SharedPreferences.getInstance();
    if (mounted) {
      setState(() {
        userName = prefs.getString('name') ?? 'User';
        userGoal = prefs.getString('goal') ?? 'Maintain health';
        healthConditions = prefs.getStringList('healthConditions') ?? [];
        dietaryPreferences = prefs.getStringList('dietaryPreferences') ?? [];
      });
      _calculateHealthMetrics();
      _generateInsights();
    }
  }

  Future<void> _loadTodayNutrition() async {
    final today = DateFormat('yyyy-MM-dd').format(DateTime.now());
    final totals = await DatabaseHelper.instance.getDailyTotals(today);
    if (mounted) {
      setState(() {
        todayNutrition = totals;
      });
      _generateDailyConditionInsight();
    }
  }

  Future<void> _load7DaysTrends() async {
    List<Map<String, dynamic>> trends = [];
    final now = DateTime.now();

    for (int i = 6; i >= 0; i--) {
      final date = now.subtract(Duration(days: i));
      final dateStr = DateFormat('yyyy-MM-dd').format(date);
      final dayName = DateFormat('EEE').format(date);
      final totals = await DatabaseHelper.instance.getDailyTotals(dateStr);

      trends.add({
        'date': dateStr,
        'day': dayName,
        'calories': totals['calories'] ?? 0,
        'protein': totals['protein'] ?? 0,
        'carbs': totals['carbs'] ?? 0,
        'fat': totals['fat'] ?? 0,
      });
    }

    if (mounted) {
      setState(() {
        last7DaysTrends = trends;
      });
    }
  }

  void _generateDailyConditionInsight() {
    String insight = '';
    final cals = todayNutrition['calories'] ?? 0;
    final carbs = todayNutrition['carbs'] ?? 0;
    final protein = todayNutrition['protein'] ?? 0;
    final fat = todayNutrition['fat'] ?? 0;
    final targetCals = double.tryParse(dailyCalorieTarget) ?? 2000;

    // Calculate carb percentage
    double carbPercent = 0;
    if (cals > 0) {
      carbPercent = (carbs * 4 / cals) * 100;
    }

    // Condition-based insights
    if (healthConditions.contains('Type 2 Diabetes')) {
      if (carbPercent > 55) {
        insight =
            '🍎 Your carbohydrate intake is slightly high for diabetes. Try focusing on slow-digesting carbs today.';
      } else if (cals > 0) {
        insight =
            '✅ Good carb control today! Keep choosing low-glycemic options to avoid glucose spikes.';
      } else {
        insight =
            '📊 Choose low-glycemic foods today to support stable blood sugar levels.';
      }
    } else if (healthConditions.contains('Hypertension (High BP)')) {
      if (fat > 65) {
        insight =
            '❤️ Try limiting oily foods today to support heart health. Choose steamed or grilled options.';
      } else {
        insight =
            '🧂 Remember to reduce salty packaged items today. Your heart will thank you!';
      }
    } else if (healthConditions.contains('Thyroid Disorder')) {
      insight =
          '🥛 Include iodine-rich foods like dairy and eggs today to support thyroid function.';
    } else if (healthConditions.contains('PCOS')) {
      insight =
          '🥗 Choose high-fiber foods today like vegetables and whole grains to support hormone balance.';
    } else if (healthConditions.contains('Heart Disease')) {
      insight =
          '🥜 Pick heart-healthy fats today like nuts, avocado, or olive oil instead of saturated fats.';
    } else if (healthConditions.contains('Kidney Disease')) {
      insight =
          '⚠️ Remember to avoid high-potassium foods today. Monitor your protein intake.';
    } else if (userGoal == 'Weight Gain' && cals < targetCals * 0.9) {
      insight =
          '📈 You\'re below your calorie target today. Add a calorie-dense snack like nuts or smoothies.';
    } else if (userGoal == 'Weight Loss' && cals > targetCals * 1.1) {
      insight =
          '⚖️ Try a lighter dinner to stay within your calorie target and support your weight loss goal.';
    } else if (cals > 0) {
      insight =
          '✨ Keep maintaining balanced meals throughout the day. You\'re doing great!';
    } else {
      insight =
          '🍽️ Start logging your meals today to get personalized nutrition insights!';
    }

    setState(() {
      dailyConditionInsight = insight;
    });
  }

  void _calculateHealthMetrics() {
    final prefs = SharedPreferences.getInstance();
    prefs.then((p) {
      final weight = double.tryParse(p.getString('weight') ?? '') ?? 0;
      final height = double.tryParse(p.getString('height') ?? '') ?? 0;
      final age = int.tryParse(p.getString('age') ?? '') ?? 0;
      final gender = p.getString('gender') ?? 'Prefer not to say';
      final activityLevel = p.getString('activityLevel') ?? 'Moderate';

      if (weight > 0 && height > 0) {
        final heightInMeters = height / 100;
        final calculatedBmi = weight / (heightInMeters * heightInMeters);
        setState(() {
          bmi = double.parse(calculatedBmi.toStringAsFixed(1));
          bmiStatus = _getBmiStatus(bmi);
        });
      }

      // Calculate dynamic calorie target using Mifflin-St Jeor BMR formula
      if (weight > 0 && height > 0 && age > 0) {
        final target = _calculateDailyCalorieTarget(
          weight: weight,
          height: height,
          age: age,
          gender: gender,
          activityLevel: activityLevel,
          goal: userGoal,
        );

        setState(() {
          dailyCalorieTarget = target.round().toString();
          macroTargets = _calculateMacroTargets(target);
        });
      } else {
        // Fallback to simple goal-based targets if data incomplete
        int target = 2000;
        if (userGoal == 'Weight Loss') target = 1800;
        if (userGoal == 'Weight Gain') target = 2500;
        if (userGoal == 'Muscle Building') target = 2300;

        setState(() {
          dailyCalorieTarget = target.toString();
          macroTargets = _calculateMacroTargets(target.toDouble());
        });
      }
    });
  }

  // Mifflin-St Jeor BMR formula + activity level + goal adjustment
  double _calculateDailyCalorieTarget({
    required double weight,
    required double height,
    required int age,
    required String gender,
    required String activityLevel,
    required String goal,
  }) {
    // Step 1: Calculate BMR (Basal Metabolic Rate)
    double bmr;
    if (gender == 'Male') {
      bmr = (10 * weight) + (6.25 * height) - (5 * age) + 5;
    } else if (gender == 'Female') {
      bmr = (10 * weight) + (6.25 * height) - (5 * age) - 161;
    } else {
      // Prefer not to say - use average of both
      bmr = (10 * weight) + (6.25 * height) - (5 * age) - 78;
    }

    // Step 2: Apply activity level multiplier
    double tdee; // Total Daily Energy Expenditure
    switch (activityLevel) {
      case 'Sedentary':
        tdee = bmr * 1.2;
        break;
      case 'Light':
        tdee = bmr * 1.375;
        break;
      case 'Moderate':
        tdee = bmr * 1.55;
        break;
      case 'Active':
        tdee = bmr * 1.725;
        break;
      case 'Very Active':
        tdee = bmr * 1.9;
        break;
      default:
        tdee = bmr * 1.55; // Default to moderate
    }

    // Step 3: Adjust for goal
    double targetCalories;
    switch (goal) {
      case 'Weight Loss':
        targetCalories = tdee - 500; // 500 cal deficit = 0.5kg/week loss
        break;
      case 'Weight Gain':
        targetCalories = tdee + 500; // 500 cal surplus = 0.5kg/week gain
        break;
      case 'Muscle Building':
        targetCalories = tdee + 300; // Moderate surplus for muscle
        break;
      default:
        targetCalories = tdee; // Maintain weight
    }

    return targetCalories;
  }

  // Calculate macro targets based on calorie target
  Map<String, String> _calculateMacroTargets(double calories) {
    // Protein: 25% of calories (mid-range of 20-30%)
    final proteinCals = calories * 0.25;
    final proteinGrams = (proteinCals / 4).round(); // 4 cal/g

    // Fat: 27.5% of calories (mid-range of 25-30%)
    final fatCals = calories * 0.275;
    final fatGrams = (fatCals / 9).round(); // 9 cal/g

    // Carbs: 47.5% of calories (mid-range of 40-55%)
    final carbCals = calories * 0.475;
    final carbGrams = (carbCals / 4).round(); // 4 cal/g

    return {
      'protein': '${proteinGrams}g',
      'fat': '${fatGrams}g',
      'carbs': '${carbGrams}g',
    };
  }

  String _getBmiStatus(double bmi) {
    if (bmi < 18.5) return 'Underweight';
    if (bmi < 25) return 'Normal Weight';
    if (bmi < 30) return 'Overweight';
    return 'Obese';
  }

  Color _getBmiColor(double bmi) {
    if (bmi < 18.5) return const Color(0xFF4ECDC4);
    if (bmi < 25) return const Color(0xFF56AB2F);
    if (bmi < 30) return const Color(0xFFED8F03);
    return const Color(0xFFFF6B6B);
  }

  // Generate weekly AI insights using Gemini (text-only, no images)
  Future<void> _generateWeeklyInsights() async {
    if (geminiApiKey.isEmpty) return;

    setState(() {
      isLoadingWeeklyInsight = true;
    });

    try {
      // Get last 7 days of meal data
      final meals = await DatabaseHelper.instance.getRecentMeals(7);

      // Calculate daily totals for last 7 days
      final now = DateTime.now();
      Map<String, Map<String, double>> dailyData = {};
      int mealCount = 0;

      for (int i = 6; i >= 0; i--) {
        final date = now.subtract(Duration(days: i));
        final dateStr = DateFormat('yyyy-MM-dd').format(date);
        dailyData[dateStr] = {
          'calories': 0,
          'protein': 0,
          'fat': 0,
          'carbs': 0,
          'meals': 0
        };
      }

      for (var meal in meals) {
        final date = meal['date'];
        if (dailyData.containsKey(date)) {
          dailyData[date]!['calories'] =
              (dailyData[date]!['calories']! + meal['calories']);
          dailyData[date]!['protein'] =
              (dailyData[date]!['protein']! + meal['protein']);
          dailyData[date]!['fat'] = (dailyData[date]!['fat']! + meal['fat']);
          dailyData[date]!['carbs'] =
              (dailyData[date]!['carbs']! + meal['carbs']);
          dailyData[date]!['meals'] = dailyData[date]!['meals']! + 1;
          mealCount++;
        }
      }

      if (mealCount == 0) {
        setState(() {
          weeklyAiInsight =
              '📊 Start logging meals to receive personalized weekly insights!';
          isLoadingWeeklyInsight = false;
        });
        return;
      }

      // Calculate averages
      double avgCalories = 0, avgProtein = 0, avgFat = 0, avgCarbs = 0;
      int daysWithData = 0;

      dailyData.forEach((date, data) {
        if (data['calories']! > 0) {
          avgCalories += data['calories']!;
          avgProtein += data['protein']!;
          avgFat += data['fat']!;
          avgCarbs += data['carbs']!;
          daysWithData++;
        }
      });

      // Check if we have at least 3 days of data
      if (daysWithData < 3) {
        setState(() {
          weeklyAiInsight =
              '📊 Weekly insights will appear once more meals are logged. Log at least 3 days of meals!';
          isLoadingWeeklyInsight = false;
        });
        return;
      }

      if (daysWithData > 0) {
        avgCalories /= daysWithData;
        avgProtein /= daysWithData;
        avgFat /= daysWithData;
        avgCarbs /= daysWithData;
      }

      // Build prompt for Gemini
      final prefs = await SharedPreferences.getInstance();
      final weight = prefs.getString('weight') ?? 'not specified';

      final prompt = '''
You are a nutrition expert. Analyze this weekly nutrition data and provide a brief 2-3 line personalized insight.

User Profile:
- Goal: $userGoal
- BMI: ${bmi > 0 ? bmi.toStringAsFixed(1) : 'not calculated'} ($bmiStatus)
- Weight: $weight kg
- Health Conditions: ${healthConditions.isEmpty ? 'None' : healthConditions.join(', ')}
- Dietary Preferences: ${dietaryPreferences.isEmpty ? 'None' : dietaryPreferences.join(', ')}

Weekly Summary (last 7 days):
- Average Daily Calories: ${avgCalories.round()} kcal
- Average Daily Protein: ${avgProtein.round()}g
- Average Daily Carbs: ${avgCarbs.round()}g
- Average Daily Fat: ${avgFat.round()}g
- Days with logged meals: $daysWithData/7
- Total meals logged: $mealCount
- Target Daily Calories: $dailyCalorieTarget kcal

Provide a SHORT, encouraging insight (2-3 lines max) about:
1. If their calorie intake aligns with their goal
2. One specific actionable nutrition tip
3. Encouragement or congratulations

Be conversational, supportive, and specific. Start with an emoji.''';

      // Call Gemini API (text-only, using gemini-2.0-flash for chat)
      final response = await http.post(
        Uri.parse(
            'https://generativelanguage.googleapis.com/v1beta/models/gemini-2.0-flash:generateContent?key=\$geminiApiKey'),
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
            'temperature': 0.7,
            'maxOutputTokens': 200,
          },
        }),
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data['candidates'] != null && data['candidates'].isNotEmpty) {
          final text =
              data['candidates'][0]['content']['parts'][0]['text'] ?? '';
          setState(() {
            weeklyAiInsight = text.trim();
            isLoadingWeeklyInsight = false;
          });
        }
      } else {
        setState(() {
          weeklyAiInsight =
              '💡 Weekly insights will appear here after more meals are logged.';
          isLoadingWeeklyInsight = false;
        });
      }
    } catch (e) {
      print('Error generating weekly insights: \$e');
      setState(() {
        weeklyAiInsight =
            '💡 Weekly insights will appear here after more meals are logged.';
        isLoadingWeeklyInsight = false;
      });
    }
  }

  void _generateInsights() {
    List<String> newInsights = [];

    // BMI insights
    if (bmi > 0) {
      if (bmiStatus == 'Underweight') {
        newInsights.add(
            '📈 You are underweight. Focus on nutrient-dense foods and increase calorie intake.');
      } else if (bmiStatus == 'Overweight' || bmiStatus == 'Obese') {
        newInsights.add(
            '💪 Increase protein intake to 1.6g per kg of body weight and include strength training.');
      }
    }

    // Condition-based insights
    if (healthConditions.contains('Type 2 Diabetes')) {
      newInsights.add(
          '🍎 Reduce refined carbs. Focus on whole grains, legumes, and vegetables.');
    }
    if (healthConditions.contains('Hypertension (High BP)')) {
      newInsights.add('🧂 Limit sodium intake. Aim for <2300mg per day.');
    }
    if (healthConditions.contains('High Cholesterol')) {
      newInsights.add(
          '❤️ Increase soluble fiber (oats, beans) and omega-3s (fish, flaxseed).');
    }
    if (healthConditions.contains('PCOS')) {
      newInsights.add(
          '🥗 Include anti-inflammatory foods: berries, leafy greens, nuts. Avoid refined sugars.');
    }

    // Goal-based insights
    if (userGoal == 'Weight Loss') {
      newInsights.add(
          '⚖️ Create a 500 kcal deficit daily for 0.5 kg/week weight loss.');
    }
    if (userGoal == 'Muscle Building') {
      newInsights.add(
          '🏋️ Eat 1.6-2.2g protein per kg of body weight and train with resistance.');
    }

    // Dietary preference insights
    if (dietaryPreferences.contains('Vegetarian') ||
        dietaryPreferences.contains('Vegan')) {
      newInsights.add(
          '🌿 Combine legumes with grains for complete proteins. Use fortified plant-based milk.');
    }

    if (newInsights.isEmpty) {
      newInsights.add(
          '✨ Keep up your healthy lifestyle! Stay consistent with balanced meals.');
    }

    setState(() {
      insights = newInsights;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Health Insights'),
        flexibleSpace: Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [
                const Color(0xFF667EEA).withValues(alpha: 0.05),
                Colors.transparent
              ],
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
            ),
          ),
        ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // BMI Card
            if (bmi > 0)
              Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      _getBmiColor(bmi).withValues(alpha: 0.15),
                      _getBmiColor(bmi).withValues(alpha: 0.05),
                    ],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: _getBmiColor(bmi).withValues(alpha: 0.3),
                    width: 2,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: _getBmiColor(bmi).withValues(alpha: 0.2),
                      blurRadius: 20,
                      offset: const Offset(0, 8),
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    Container(
                      width: 100,
                      height: 100,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(
                          colors: [
                            _getBmiColor(bmi),
                            _getBmiColor(bmi).withValues(alpha: 0.7)
                          ],
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: _getBmiColor(bmi).withValues(alpha: 0.3),
                            blurRadius: 15,
                            offset: const Offset(0, 5),
                          ),
                        ],
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            bmi.toString(),
                            style: const TextStyle(
                              fontSize: 32,
                              fontWeight: FontWeight.bold,
                              color: Colors.white,
                            ),
                          ),
                          const Text(
                            'BMI',
                            style: TextStyle(
                              fontSize: 12,
                              color: Colors.white70,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 20),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            bmiStatus,
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.bold,
                              color: _getBmiColor(bmi),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Your current body mass index',
                            style: TextStyle(
                              fontSize: 13,
                              color: Colors.grey[600],
                            ),
                          ),
                          const SizedBox(height: 12),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: _getBmiColor(bmi).withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              '📊 Healthy BMI: 18.5 - 24.9',
                              style: TextStyle(
                                fontSize: 12,
                                color: _getBmiColor(bmi),
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 24),

            // Daily Calorie Target
            Text(
              'Daily Nutrition Targets',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: Colors.grey[800],
              ),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Colors.grey.shade200),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.04),
                    blurRadius: 12,
                  ),
                ],
              ),
              child: Column(
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFF6B6B).withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(
                          Icons.local_fire_department_rounded,
                          color: Color(0xFFFF6B6B),
                          size: 24,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Daily Calories',
                              style: TextStyle(
                                fontSize: 13,
                                color: Colors.grey,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            Text(
                              '$dailyCalorieTarget kcal',
                              style: const TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.bold,
                                color: Color(0xFF1A1A1A),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  const Divider(),
                  const SizedBox(height: 16),
                  _buildMacroTarget('Protein', macroTargets['protein'] ?? 'N/A',
                      const Color(0xFF4ECDC4)),
                  const SizedBox(height: 12),
                  _buildMacroTarget('Fat', macroTargets['fat'] ?? 'N/A',
                      const Color(0xFFFFB75E)),
                  const SizedBox(height: 12),
                  _buildMacroTarget('Carbs', macroTargets['carbs'] ?? 'N/A',
                      const Color(0xFF667EEA)),
                ],
              ),
            ),
            const SizedBox(height: 24),

            // Daily Condition Insight Card
            Text(
              '💡 Today\'s Personalized Insight',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: Colors.grey[800],
              ),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    const Color(0xFF4ECDC4).withValues(alpha: 0.1),
                    const Color(0xFF44A08D).withValues(alpha: 0.1),
                  ],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: const Color(0xFF4ECDC4).withValues(alpha: 0.3),
                  width: 1.5,
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFF4ECDC4).withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(
                      Icons.lightbulb_outline,
                      color: Color(0xFF00897B),
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      dailyConditionInsight.isEmpty
                          ? '✨ Your daily insight will appear here based on today\'s nutrition.'
                          : dailyConditionInsight,
                      style: TextStyle(
                        fontSize: 14,
                        color: Colors.grey[800],
                        height: 1.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 32),

            // Weekly AI Insights
            Text(
              '✨ Weekly AI Insights',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: Colors.grey[800],
              ),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    const Color(0xFF667EEA).withValues(alpha: 0.12),
                    const Color(0xFF00897B).withValues(alpha: 0.12),
                  ],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: const Color(0xFF667EEA).withValues(alpha: 0.3),
                  width: 2,
                ),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFF667EEA).withValues(alpha: 0.15),
                    blurRadius: 15,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: isLoadingWeeklyInsight
                  ? const Row(
                      children: [
                        SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        SizedBox(width: 12),
                        Text(
                          'Analyzing your weekly nutrition...',
                          style: TextStyle(
                            fontSize: 14,
                            color: Colors.grey,
                            fontStyle: FontStyle.italic,
                          ),
                        ),
                      ],
                    )
                  : Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color:
                                const Color(0xFF667EEA).withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Icon(
                            Icons.auto_awesome_rounded,
                            color: Color(0xFF667EEA),
                            size: 24,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            weeklyAiInsight.isEmpty
                                ? '📊 Start logging meals to receive personalized weekly insights!'
                                : weeklyAiInsight,
                            style: TextStyle(
                              fontSize: 14,
                              color: Colors.grey[800],
                              height: 1.6,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
            ),
            const SizedBox(height: 32),

            // Nutrition Trends Section
            Text(
              '📊 7-Day Nutrition Trends',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: Colors.grey[800],
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: _buildTrendCard(
                    'Calories',
                    last7DaysTrends
                        .map((d) => d['calories'] as double)
                        .toList(),
                    'kcal',
                    const Color(0xFFFF6B6B),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _buildTrendCard(
                    'Carbs',
                    last7DaysTrends.map((d) => d['carbs'] as double).toList(),
                    'g',
                    const Color(0xFF667EEA),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _buildTrendCard(
                    'Protein',
                    last7DaysTrends.map((d) => d['protein'] as double).toList(),
                    'g',
                    const Color(0xFF4ECDC4),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 32),

            // Personalized Insights
            Text(
              '🎯 Lifestyle Recommendations',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: Colors.grey[800],
              ),
            ),
            const SizedBox(height: 12),
            ...insights.map((insight) => _buildInsightCard(insight)).toList(),
            const SizedBox(height: 32),

            // Health Focus Areas (Enhanced)
            if (healthConditions.isNotEmpty)
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '🩺 Your Health Focus Areas',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: Colors.grey[800],
                    ),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: Colors.grey.shade200),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.04),
                          blurRadius: 12,
                        ),
                      ],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: _getHealthFocusTips(),
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildTrendCard(
      String label, List<double> values, String unit, Color color) {
    final hasData = values.any((v) => v > 0);
    final avg = hasData ? values.reduce((a, b) => a + b) / values.length : 0;
    final max = hasData ? values.reduce((a, b) => a > b ? a : b) : 0;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.2)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 8,
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 12,
              color: Colors.grey[600],
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            hasData ? '${avg.round()} $unit' : '0 $unit',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.bold,
              color: color,
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 40,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: List.generate(7, (index) {
                final val = values[index];
                final height = max > 0 ? (val / max * 40) : 0.0;
                return Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 1),
                    child: Container(
                      height: height > 2 ? height : 2.0,
                      decoration: BoxDecoration(
                        color: val > 0 ? color : Colors.grey.shade200,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                );
              }),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _getHealthFocusTips() {
    List<Widget> tips = [];

    for (var condition in healthConditions) {
      String tip = '';
      IconData icon = Icons.local_hospital;

      if (condition.contains('Diabetes')) {
        tip = 'Reduce high-glycemic foods like white rice and refined sugars';
        icon = Icons.bloodtype;
      } else if (condition.contains('Hypertension') ||
          condition.contains('High BP')) {
        tip = 'Lower sodium intake and avoid processed foods';
        icon = Icons.favorite;
      } else if (condition.contains('Cholesterol')) {
        tip = 'Add more lean protein and reduce saturated fats';
        icon = Icons.monitor_heart;
      } else if (condition.contains('Thyroid')) {
        tip = 'Include iodine-rich foods like seafood and dairy';
        icon = Icons.medical_services;
      } else if (condition.contains('PCOS')) {
        tip = 'Balance carb intake and choose high-fiber foods';
        icon = Icons.health_and_safety;
      } else if (condition.contains('Heart')) {
        tip = 'Focus on omega-3 fatty acids and whole grains';
        icon = Icons.favorite_border;
      } else if (condition.contains('Kidney')) {
        tip = 'Monitor protein and potassium intake carefully';
        icon = Icons.water_drop;
      } else {
        tip = 'Maintain a balanced diet with variety';
        icon = Icons.restaurant_menu;
      }

      tips.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: const Color(0xFFFF6B6B).withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Icon(
                  icon,
                  size: 16,
                  color: const Color(0xFFFF6B6B),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      condition,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: Color(0xFF1A1A1A),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      tip,
                      style: TextStyle(
                        fontSize: 12,
                        color: Colors.grey[600],
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (tips.isEmpty) {
      tips.add(
        Text(
          'No specific health conditions tracked. Continue eating balanced meals!',
          style: TextStyle(
            fontSize: 13,
            color: Colors.grey[600],
          ),
        ),
      );
    }

    return tips;
  }

  Widget _buildMacroTarget(String label, String value, Color color) {
    // Level 3: Enhanced with icons
    IconData icon;
    if (label == 'Protein') {
      icon = Icons.fitness_center_rounded;
    } else if (label == 'Fat') {
      icon = Icons.water_drop_rounded;
    } else {
      icon = Icons.grain_rounded;
    }

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: color.withValues(alpha: 0.3),
        ),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.2),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(icon, color: color, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: Colors.grey[700],
              ),
            ),
          ),
          Text(
            value,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.bold,
              color: color,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInsightCard(String insight) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: Colors.grey.shade200,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 10,
          ),
        ],
      ),
      child: Text(
        insight,
        style: TextStyle(
          fontSize: 14,
          color: Colors.grey[800],
          height: 1.6,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }
}

// --- Beautiful Profile Page ---
class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key});

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  String name = '';
  String age = '';
  String weight = '';
  String height = '';
  String selectedGender = 'Prefer not to say';
  String selectedActivityLevel = 'Moderate';
  List<String> healthConditions = [];
  List<String> dietaryPreferences = [];
  String goal = 'Maintain health';

  // Patient Profile fields
  String patientName = '';
  String patientId = '';
  String roomNumber = '';
  String bedNumber = '';
  String doctorEmail = '';

  final List<String> conditionOptions = [
    'Type 2 Diabetes',
    'Type 1 Diabetes',
    'Hypertension (High BP)',
    'Heart Disease',
    'PCOS',
    'Thyroid Disorder',
    'High Cholesterol',
    'Kidney Disease',
    'None',
  ];

  final List<String> preferenceOptions = [
    'Vegetarian',
    'Vegan',
    'Non-vegetarian',
    'Eggetarian',
    'Jain',
    'Dairy-free',
    'Gluten-free',
    'Nut Allergy',
  ];

  final List<String> activityLevelOptions = [
    'Sedentary',
    'Light',
    'Moderate',
    'Active',
    'Very Active',
  ];

  final List<String> goalOptions = [
    'Weight Loss',
    'Weight Gain',
    'Muscle Building',
    'Maintain health',
    'Manage diabetes',
    'Improve heart health',
    'Better digestion',
  ];

  @override
  void initState() {
    super.initState();
    _loadProfile();
  }

  Future<void> _loadProfile() async {
    final prefs = await SharedPreferences.getInstance();
    if (mounted) {
      setState(() {
        name = prefs.getString('name') ?? '';
        age = prefs.getString('age') ?? '';
        weight = prefs.getString('weight') ?? '';
        height = prefs.getString('height') ?? '';
        selectedGender = prefs.getString('gender') ?? 'Prefer not to say';
        selectedActivityLevel = prefs.getString('activityLevel') ?? 'Moderate';
        healthConditions = prefs.getStringList('healthConditions') ?? [];
        dietaryPreferences = prefs.getStringList('dietaryPreferences') ?? [];
        goal = prefs.getString('goal') ?? 'Maintain health';
      });
    }

    // Load patient profile from database (mobile only)
    if (!kIsWeb) {
      try {
        final profile = await DatabaseHelper.instance.getPatientProfile();
        if (profile != null && mounted) {
          setState(() {
            patientName = profile.patientName;
            patientId = profile.patientId;
            roomNumber = profile.roomNumber ?? '';
            bedNumber = profile.bedNumber ?? '';
            doctorEmail = profile.doctorEmail ?? '';
          });
        }
      } catch (e) {
        print('Error loading patient profile: $e');
      }
    }
  }

  Future<void> _saveProfile() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('name', name);
    await prefs.setString('age', age);
    await prefs.setString('weight', weight);
    await prefs.setString('height', height);
    await prefs.setString('gender', selectedGender);
    await prefs.setString('activityLevel', selectedActivityLevel);
    await prefs.setStringList('healthConditions', healthConditions);
    await prefs.setStringList('dietaryPreferences', dietaryPreferences);
    await prefs.setString('goal', goal);

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Row(
            children: [
              Icon(Icons.check_circle_rounded, color: Colors.white),
              SizedBox(width: 12),
              Text('Profile saved successfully!',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
            ],
          ),
          backgroundColor: const Color(0xFF4ECDC4),
          behavior: SnackBarBehavior.floating,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  bool _isValidEmail(String email) {
    if (email.trim().isEmpty) return true; // Optional field
    final emailRegex = RegExp(
      r'^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$',
    );
    return emailRegex.hasMatch(email.trim());
  }

  Future<void> _savePatientProfile() async {
    // Validation
    if (patientName.trim().isEmpty || patientId.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Row(
            children: [
              Icon(Icons.error_outline, color: Colors.white),
              SizedBox(width: 12),
              Text('Patient Name and Patient ID are required'),
            ],
          ),
          backgroundColor: Colors.red,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    // Validate email format
    if (doctorEmail.trim().isNotEmpty && !_isValidEmail(doctorEmail)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Row(
            children: [
              Icon(Icons.error_outline, color: Colors.white),
              SizedBox(width: 12),
              Text('Please enter a valid email address'),
            ],
          ),
          backgroundColor: Colors.red,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    if (!kIsWeb) {
      try {
        final profile = PatientProfile(
          patientName: patientName.trim(),
          patientId: patientId.trim(),
          roomNumber: roomNumber.trim().isEmpty ? null : roomNumber.trim(),
          bedNumber: bedNumber.trim().isEmpty ? null : bedNumber.trim(),
          doctorEmail: doctorEmail.trim().isEmpty ? null : doctorEmail.trim(),
          timestamp: DateTime.now().toIso8601String(),
        );

        await DatabaseHelper.instance.savePatientProfile(profile);

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: const Row(
                children: [
                  Icon(Icons.check_circle_rounded, color: Colors.white),
                  SizedBox(width: 12),
                  Text('Patient Profile saved successfully!'),
                ],
              ),
              backgroundColor: Colors.green,
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Error saving patient profile: $e'),
              backgroundColor: Colors.red,
            ),
          );
        }
      }
    } else {
      // Web: show message that feature is mobile-only
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content:
                Text('Patient Profile storage is available on mobile app only'),
            backgroundColor: Colors.orange,
          ),
        );
      }
    }
  }

  // Level 4: Custom Goals Dialog
  Future<void> _showCustomGoalsDialog() async {
    final prefs = await SharedPreferences.getInstance();
    final TextEditingController calorieController = TextEditingController(
      text: prefs.getDouble('customCalorieGoal')?.toString() ?? '',
    );
    final TextEditingController proteinController = TextEditingController(
      text: prefs.getDouble('customProteinGoal')?.toString() ?? '',
    );
    final TextEditingController fatController = TextEditingController(
      text: prefs.getDouble('customFatGoal')?.toString() ?? '',
    );
    final TextEditingController carbsController = TextEditingController(
      text: prefs.getDouble('customCarbsGoal')?.toString() ?? '',
    );

    await showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Custom Nutrition Goals'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Leave empty to use automatic BMR-based calculations',
                style: TextStyle(fontSize: 12, color: Colors.grey),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: calorieController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Daily Calories (kcal)',
                  border: OutlineInputBorder(),
                  hintText: 'e.g., 2000',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: proteinController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Daily Protein (g)',
                  border: OutlineInputBorder(),
                  hintText: 'e.g., 150',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: fatController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Daily Fat (g)',
                  border: OutlineInputBorder(),
                  hintText: 'e.g., 67',
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: carbsController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Daily Carbs (g)',
                  border: OutlineInputBorder(),
                  hintText: 'e.g., 225',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              // Clear custom goals
              await prefs.remove('customCalorieGoal');
              await prefs.remove('customProteinGoal');
              await prefs.remove('customFatGoal');
              await prefs.remove('customCarbsGoal');
              if (mounted) {
                Navigator.pop(context);
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text(
                        'Custom goals cleared. Using BMR-based calculations.'),
                    backgroundColor: Colors.orange,
                  ),
                );
              }
            },
            child: const Text('Clear All'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () async {
              // Save custom goals
              if (calorieController.text.isNotEmpty) {
                await prefs.setDouble('customCalorieGoal',
                    double.tryParse(calorieController.text) ?? 0);
              } else {
                await prefs.remove('customCalorieGoal');
              }

              if (proteinController.text.isNotEmpty) {
                await prefs.setDouble('customProteinGoal',
                    double.tryParse(proteinController.text) ?? 0);
              } else {
                await prefs.remove('customProteinGoal');
              }

              if (fatController.text.isNotEmpty) {
                await prefs.setDouble(
                    'customFatGoal', double.tryParse(fatController.text) ?? 0);
              } else {
                await prefs.remove('customFatGoal');
              }

              if (carbsController.text.isNotEmpty) {
                await prefs.setDouble('customCarbsGoal',
                    double.tryParse(carbsController.text) ?? 0);
              } else {
                await prefs.remove('customCarbsGoal');
              }

              if (mounted) {
                Navigator.pop(context);
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Custom goals saved!'),
                    backgroundColor: Colors.green,
                  ),
                );
              }
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF00897B),
              foregroundColor: Colors.white,
            ),
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('My Profile'),
        flexibleSpace: Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [
                const Color(0xFF00897B).withOpacity(0.05),
                Colors.transparent
              ],
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
            ),
          ),
        ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Profile Avatar
            Center(
              child: Container(
                width: 100,
                height: 100,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                      colors: [Color(0xFF00897B), Color(0xFF4DB6AC)]),
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFF00897B).withOpacity(0.3),
                      blurRadius: 20,
                      offset: const Offset(0, 10),
                    ),
                  ],
                ),
                child: const Icon(Icons.person_rounded,
                    size: 50, color: Colors.white),
              ),
            ),
            const SizedBox(height: 32),

            // Basic Info Section
            _buildSectionTitle('Basic Information'),
            const SizedBox(height: 16),
            _buildTextField('Name', name, (val) => setState(() => name = val)),
            const SizedBox(height: 12),
            _buildTextField('Age', age, (val) => setState(() => age = val),
                keyboardType: TextInputType.number),
            const SizedBox(height: 12),
            _buildTextField(
                'Weight (kg)', weight, (val) => setState(() => weight = val),
                keyboardType: TextInputType.number),
            const SizedBox(height: 12),
            _buildTextField(
                'Height (cm)', height, (val) => setState(() => height = val),
                keyboardType: TextInputType.number),
            const SizedBox(height: 12),
            _buildGenderSelector(),
            const SizedBox(height: 12),
            _buildActivityLevelSelector(),
            const SizedBox(height: 12),
            _buildThemeSelector(), // Level 4: Theme Toggle
            const SizedBox(height: 32),

            // Health Goal Section
            _buildSectionTitle('Health Goal'),
            const SizedBox(height: 16),
            _buildGoalSelector(),
            const SizedBox(height: 32),

            // Health Conditions Section
            _buildSectionTitle('Health Conditions'),
            const SizedBox(height: 16),
            _buildMultiSelectChips(conditionOptions, healthConditions,
                (selected) {
              setState(() => healthConditions = selected);
            }),
            const SizedBox(height: 32),

            // Dietary Preferences Section
            _buildSectionTitle('Dietary Preferences'),
            const SizedBox(height: 16),
            _buildMultiSelectChips(preferenceOptions, dietaryPreferences,
                (selected) {
              setState(() => dietaryPreferences = selected);
            }),
            const SizedBox(height: 32),

            // Level 4: Custom Goals Settings Button
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _showCustomGoalsDialog,
                icon: const Icon(Icons.tune_rounded),
                label: const Text(
                  'Custom Nutrition Goals',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                ),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  side: const BorderSide(color: Color(0xFF00897B), width: 2),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16)),
                  foregroundColor: const Color(0xFF00897B),
                ),
              ),
            ),
            const SizedBox(height: 16),

            // Level 7: Weight Tracking Button
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (context) => const WeightTrackingPage()),
                  );
                },
                icon: const Icon(Icons.monitor_weight_outlined),
                label: const Text('Weight Tracking'),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16)),
                  side: const BorderSide(color: Color(0xFF00897B), width: 2),
                  foregroundColor: const Color(0xFF00897B),
                ),
              ),
            ),
            const SizedBox(height: 16),

            // Patient Profile Section
            _buildSectionTitle('Patient Profile'),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                    color: const Color(0xFFE91E63).withOpacity(0.3), width: 2),
                boxShadow: [
                  BoxShadow(
                    color: const Color(0xFFE91E63).withOpacity(0.1),
                    blurRadius: 8,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: const Color(0xFFE91E63).withOpacity(0.1),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Icon(
                          Icons.medical_information_rounded,
                          color: Color(0xFFE91E63),
                          size: 24,
                        ),
                      ),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: Text(
                          'Hospital Patient Information',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFF1A1A1A),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  _buildTextField(
                    'Patient Name *',
                    patientName,
                    (val) => setState(() => patientName = val),
                  ),
                  const SizedBox(height: 12),
                  _buildTextField(
                    'Patient ID *',
                    patientId,
                    (val) => setState(() => patientId = val),
                  ),
                  const SizedBox(height: 12),
                  _buildTextField(
                    'Room Number',
                    roomNumber,
                    (val) => setState(() => roomNumber = val),
                  ),
                  const SizedBox(height: 12),
                  _buildTextField(
                    'Bed Number',
                    bedNumber,
                    (val) => setState(() => bedNumber = val),
                  ),
                  const SizedBox(height: 12),
                  _buildTextField(
                    'Doctor Email',
                    doctorEmail,
                    (val) => setState(() => doctorEmail = val),
                    keyboardType: TextInputType.emailAddress,
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: _savePatientProfile,
                      style: ElevatedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        backgroundColor: const Color(0xFFE91E63),
                        foregroundColor: Colors.white,
                        elevation: 0,
                      ),
                      child: const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.save_rounded, size: 20),
                          SizedBox(width: 8),
                          Text(
                            'Save Patient Profile',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '* Required fields',
                    style: TextStyle(
                      fontSize: 12,
                      color: Colors.grey.shade600,
                      fontStyle: FontStyle.italic,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 32),

            // Save Button
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: _saveProfile,
                style: ElevatedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16)),
                  elevation: 0,
                  backgroundColor: Colors.transparent,
                  shadowColor: Colors.transparent,
                ),
                child: Ink(
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                        colors: [Color(0xFF00897B), Color(0xFF4DB6AC)]),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Container(
                    alignment: Alignment.center,
                    constraints: const BoxConstraints(minHeight: 50),
                    child: const Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.save_rounded, color: Colors.white),
                        SizedBox(width: 12),
                        Text(
                          'Save Profile',
                          style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                              color: Colors.white),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 20),
          ],
        ),
      ),
    );
  }

  Widget _buildSectionTitle(String title) {
    return Text(
      title,
      style: const TextStyle(
          fontSize: 20, fontWeight: FontWeight.bold, color: Color(0xFF1A1A1A)),
    );
  }

  Widget _buildTextField(String label, String value, Function(String) onChanged,
      {TextInputType? keyboardType}) {
    return TextField(
      controller: TextEditingController(text: value)
        ..selection = TextSelection.collapsed(offset: value.length),
      onChanged: onChanged,
      keyboardType: keyboardType,
      decoration: InputDecoration(
        labelText: label,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
        filled: true,
        fillColor: Colors.white,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      ),
    );
  }

  Widget _buildGenderSelector() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.grey.shade300),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Gender',
              style: TextStyle(
                  fontSize: 14,
                  color: Colors.grey[700],
                  fontWeight: FontWeight.w500)),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            children: ['Male', 'Female', 'Prefer not to say'].map((gender) {
              final isSelected = selectedGender == gender;
              return ChoiceChip(
                label: Text(gender),
                selected: isSelected,
                onSelected: (selected) {
                  if (selected) setState(() => selectedGender = gender);
                },
                selectedColor: const Color(0xFF00897B).withOpacity(0.2),
                backgroundColor: Colors.grey.shade100,
                labelStyle: TextStyle(
                  color:
                      isSelected ? const Color(0xFF00897B) : Colors.grey[700],
                  fontWeight: isSelected ? FontWeight.w600 : FontWeight.normal,
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  Widget _buildActivityLevelSelector() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.grey.shade300),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('Activity Level',
                  style: TextStyle(
                      fontSize: 14,
                      color: Colors.grey[700],
                      fontWeight: FontWeight.w500)),
              const SizedBox(width: 6),
              Tooltip(
                message:
                    'Sedentary: Little/no exercise\nLight: 1-3 days/week\nModerate: 3-5 days/week\nActive: 6-7 days/week\nVery Active: Twice per day',
                child:
                    Icon(Icons.info_outline, size: 16, color: Colors.grey[600]),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: activityLevelOptions.map((level) {
              final isSelected = selectedActivityLevel == level;
              return ChoiceChip(
                label: Text(level),
                selected: isSelected,
                onSelected: (selected) {
                  if (selected) setState(() => selectedActivityLevel = level);
                },
                selectedColor: const Color(0xFF00897B).withOpacity(0.2),
                backgroundColor: Colors.grey.shade100,
                labelStyle: TextStyle(
                  color:
                      isSelected ? const Color(0xFF00897B) : Colors.grey[700],
                  fontWeight: isSelected ? FontWeight.w600 : FontWeight.normal,
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  // Level 4: Theme Selector
  Widget _buildThemeSelector() {
    final currentThemeMode =
        context.findAncestorStateOfType<_NutritionAppState>()?.themeMode ??
            ThemeMode.system;
    String themeModeStr = currentThemeMode == ThemeMode.light
        ? 'Light'
        : (currentThemeMode == ThemeMode.dark ? 'Dark' : 'System');

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.grey.shade300),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.brightness_6, size: 20, color: Colors.grey[700]),
              const SizedBox(width: 8),
              Text('Theme',
                  style: TextStyle(
                      fontSize: 14,
                      color: Colors.grey[700],
                      fontWeight: FontWeight.w500)),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: ['Light', 'Dark', 'System'].map((theme) {
              final isSelected = themeModeStr == theme;
              return ChoiceChip(
                label: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      theme == 'Light'
                          ? Icons.light_mode
                          : (theme == 'Dark'
                              ? Icons.dark_mode
                              : Icons.brightness_auto),
                      size: 16,
                      color: isSelected
                          ? const Color(0xFF00897B)
                          : Colors.grey[700],
                    ),
                    const SizedBox(width: 6),
                    Text(theme),
                  ],
                ),
                selected: isSelected,
                onSelected: (selected) async {
                  if (selected) {
                    ThemeMode newMode;
                    if (theme == 'Light') {
                      newMode = ThemeMode.light;
                    } else if (theme == 'Dark') {
                      newMode = ThemeMode.dark;
                    } else {
                      newMode = ThemeMode.system;
                    }

                    // Update theme
                    context
                        .findAncestorStateOfType<_NutritionAppState>()
                        ?.updateTheme(newMode);

                    // Save preference
                    final prefs = await SharedPreferences.getInstance();
                    await prefs.setString('themeMode', theme.toLowerCase());

                    // Rebuild to show updated selection
                    setState(() {});
                  }
                },
                selectedColor: const Color(0xFF00897B).withOpacity(0.2),
                backgroundColor: Colors.grey.shade100,
                labelStyle: TextStyle(
                  color:
                      isSelected ? const Color(0xFF00897B) : Colors.grey[700],
                  fontWeight: isSelected ? FontWeight.w600 : FontWeight.normal,
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  Widget _buildGoalSelector() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.grey.shade300),
      ),
      child: DropdownButtonFormField<String>(
        value: goal,
        decoration: const InputDecoration(
          border: InputBorder.none,
          contentPadding: EdgeInsets.zero,
        ),
        items: goalOptions
            .map((g) => DropdownMenuItem(value: g, child: Text(g)))
            .toList(),
        onChanged: (val) {
          if (val != null) setState(() => goal = val);
        },
      ),
    );
  }

  Widget _buildMultiSelectChips(List<String> options, List<String> selected,
      Function(List<String>) onChanged) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: options.map((option) {
        final isSelected = selected.contains(option);
        return FilterChip(
          label: Text(option),
          selected: isSelected,
          onSelected: (bool value) {
            List<String> newSelected = List.from(selected);
            if (value) {
              newSelected.add(option);
            } else {
              newSelected.remove(option);
            }
            onChanged(newSelected);
          },
          selectedColor: const Color(0xFF00897B).withOpacity(0.2),
          backgroundColor: Colors.white,
          checkmarkColor: const Color(0xFF00897B),
          labelStyle: TextStyle(
            color: isSelected ? const Color(0xFF00897B) : Colors.grey[700],
            fontWeight: isSelected ? FontWeight.w600 : FontWeight.normal,
          ),
          side: BorderSide(
              color:
                  isSelected ? const Color(0xFF00897B) : Colors.grey.shade300),
        );
      }).toList(),
    );
  }
}

// --- Meal History Page ---
class MealHistoryPage extends StatefulWidget {
  const MealHistoryPage({super.key});

  @override
  State<MealHistoryPage> createState() => _MealHistoryPageState();
}

class _MealHistoryPageState extends State<MealHistoryPage> {
  List<Map<String, dynamic>> meals = [];
  bool isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadMeals();
  }

  Future<void> _loadMeals() async {
    final data = await DatabaseHelper.instance.getRecentMeals(30);
    if (mounted) {
      setState(() {
        meals = data;
        isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Meal History')),
      body: isLoading
          ? const Center(child: CircularProgressIndicator())
          : meals.isEmpty
              ? Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.restaurant_menu,
                          size: 80, color: Colors.grey.shade300),
                      const SizedBox(height: 16),
                      Text('No meals logged yet',
                          style: TextStyle(
                              fontSize: 18, color: Colors.grey.shade600)),
                      const SizedBox(height: 8),
                      Text('Scan your first meal to get started!',
                          style: TextStyle(color: Colors.grey.shade500)),
                    ],
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.all(16),
                  itemCount: meals.length,
                  itemBuilder: (context, index) {
                    final meal = meals[index];
                    final portionSize = meal['portion_size'] ?? 100.0;
                    return Card(
                      margin: const EdgeInsets.only(bottom: 12),
                      child: ListTile(
                        leading: Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: const Color(0xFF00897B).withOpacity(0.1),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(_getMealIcon(meal['meal_type']),
                              color: const Color(0xFF00897B)),
                        ),
                        title: Text(meal['name'],
                            style:
                                const TextStyle(fontWeight: FontWeight.w600)),
                        subtitle: Text(
                            '${meal['meal_type']} • ${meal['date']}\n${meal['calories'].round()} kcal • ${portionSize.round()}g'),
                        isThreeLine: true,
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              icon: const Icon(Icons.edit_outlined,
                                  color: Color(0xFF00897B)),
                              onPressed: () => _editPortionSize(meal),
                            ),
                            IconButton(
                              icon: const Icon(Icons.delete_outline,
                                  color: Colors.red),
                              onPressed: () async {
                                await DatabaseHelper.instance
                                    .deleteMeal(meal['id']);
                                _loadMeals();
                              },
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
    );
  }

  IconData _getMealIcon(String mealType) {
    switch (mealType) {
      case 'Breakfast':
        return Icons.breakfast_dining_rounded;
      case 'Lunch':
        return Icons.lunch_dining_rounded;
      case 'Dinner':
        return Icons.dinner_dining_rounded;
      case 'Snack':
        return Icons.fastfood_rounded;
      default:
        return Icons.restaurant_rounded;
    }
  }

  // Level 2: Portion editing dialog
  Future<void> _editPortionSize(Map<String, dynamic> meal) async {
    final currentPortion = meal['portion_size'] ?? 100.0;
    double newPortion = currentPortion;

    final result = await showDialog<double>(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setState) {
            return AlertDialog(
              title: const Text('Edit Portion Size'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('${meal['name']}',
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 20),
                  Text('${newPortion.round()} grams',
                      style: const TextStyle(
                          fontSize: 24, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 20),
                  Slider(
                    value: newPortion,
                    min: 10,
                    max: 500,
                    divisions: 49,
                    activeColor: const Color(0xFF00897B),
                    label: '${newPortion.round()}g',
                    onChanged: (value) {
                      setState(() {
                        newPortion = value;
                      });
                    },
                  ),
                  const SizedBox(height: 10),
                  // Show recalculated values
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.grey[100],
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Column(
                      children: [
                        Text('Adjusted Nutrition',
                            style: TextStyle(
                                fontSize: 12, color: Colors.grey[700])),
                        const SizedBox(height: 8),
                        Text(
                          '${(meal['calories'] * newPortion / currentPortion).round()} kcal',
                          style: const TextStyle(
                              fontSize: 16, fontWeight: FontWeight.bold),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Cancel'),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF00897B),
                    foregroundColor: Colors.white,
                  ),
                  onPressed: () => Navigator.pop(context, newPortion),
                  child: const Text('Save'),
                ),
              ],
            );
          },
        );
      },
    );

    if (result != null && result != currentPortion) {
      // Recalculate nutrition values based on new portion
      final multiplier = result / currentPortion;
      final updatedMeal = {
        'name': meal['name'],
        'calories': meal['calories'] * multiplier,
        'protein': meal['protein'] * multiplier,
        'fat': meal['fat'] * multiplier,
        'carbs': meal['carbs'] * multiplier,
        'date': meal['date'],
        'meal_type': meal['meal_type'],
        'portion_size': result,
      };

      await DatabaseHelper.instance.updateMeal(meal['id'], updatedMeal);
      _loadMeals();

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Portion size updated!'),
            backgroundColor: Color(0xFF00897B),
          ),
        );
      }
    }
  }
}

// --- Level 4: Mood Tracker Page ---
class MoodTrackerPage extends StatefulWidget {
  const MoodTrackerPage({super.key});

  @override
  State<MoodTrackerPage> createState() => _MoodTrackerPageState();
}

class _MoodTrackerPageState extends State<MoodTrackerPage> {
  MoodEntry? todayMood;
  List<MoodEntry> recentMoods = [];
  bool isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadMoods();
  }

  Future<void> _loadMoods() async {
    setState(() => isLoading = true);

    final today = await DatabaseHelper.instance.getTodayMood();
    final endDate = DateTime.now();
    final startDate = endDate.subtract(const Duration(days: 30));
    final startDateStr = DateFormat('yyyy-MM-dd').format(startDate);
    final endDateStr = DateFormat('yyyy-MM-dd').format(endDate);
    final moods = await DatabaseHelper.instance
        .getMoodsByDateRange(startDateStr, endDateStr);

    setState(() {
      todayMood = today;
      recentMoods = moods;
      isLoading = false;
    });
  }

  Future<void> _saveMood(String mood) async {
    final now = DateTime.now();
    final moodEntry = MoodEntry(
      mood: mood,
      date: DateFormat('yyyy-MM-dd').format(now),
      timestamp: now.toIso8601String(),
    );
    await DatabaseHelper.instance.insertMood(moodEntry);

    // Level 7: Update mood streak
    await DatabaseHelper.instance.updateStreak('mood');

    await _loadMoods();

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Mood saved: $mood'),
          backgroundColor: Colors.green,
          duration: const Duration(seconds: 2),
        ),
      );
    }
  }

  String _getMoodEmoji(String mood) {
    switch (mood) {
      case 'Happy':
        return '🙂';
      case 'Neutral':
        return '😐';
      case 'Stressed':
        return '😣';
      case 'Tired':
        return '😴';
      case 'Energetic':
        return '💪';
      default:
        return '😐';
    }
  }

  Color _getMoodColor(String mood) {
    switch (mood) {
      case 'Happy':
        return Colors.green;
      case 'Neutral':
        return Colors.blue;
      case 'Stressed':
        return Colors.orange;
      case 'Tired':
        return Colors.purple;
      case 'Energetic':
        return Colors.amber;
      default:
        return Colors.grey;
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Mood Tracker',
            style: TextStyle(fontWeight: FontWeight.bold)),
        backgroundColor: isDarkMode ? const Color(0xFF1E1E1E) : Colors.white,
        elevation: 0,
      ),
      body: isLoading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Today's Mood Section
                  Container(
                    padding: const EdgeInsets.all(24),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: isDarkMode
                            ? [const Color(0xFF2D2D2D), const Color(0xFF3D3D3D)]
                            : [Colors.purple.shade50, Colors.purple.shade100],
                      ),
                      borderRadius: BorderRadius.circular(20),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.purple.withOpacity(0.1),
                          blurRadius: 15,
                          offset: const Offset(0, 5),
                        ),
                      ],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'How are you feeling today?',
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                            color: isDarkMode ? Colors.white : Colors.black87,
                          ),
                        ),
                        if (todayMood != null) ...[
                          const SizedBox(height: 12),
                          Text(
                            'Today\'s mood: ${_getMoodEmoji(todayMood!.mood)} ${todayMood!.mood}',
                            style: TextStyle(
                              fontSize: 16,
                              color: isDarkMode
                                  ? Colors.grey.shade300
                                  : Colors.grey.shade700,
                            ),
                          ),
                        ],
                        const SizedBox(height: 20),
                        // Mood Buttons
                        Wrap(
                          spacing: 12,
                          runSpacing: 12,
                          children: [
                            'Happy',
                            'Neutral',
                            'Stressed',
                            'Tired',
                            'Energetic'
                          ].map((mood) {
                            final isSelected = todayMood?.mood == mood;
                            return ElevatedButton(
                              onPressed: () => _saveMood(mood),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: isSelected
                                    ? _getMoodColor(mood)
                                    : (isDarkMode
                                        ? Colors.grey.shade800
                                        : Colors.white),
                                foregroundColor: isSelected
                                    ? Colors.white
                                    : (isDarkMode
                                        ? Colors.white
                                        : Colors.black87),
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 20, vertical: 14),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  side: BorderSide(
                                    color: isSelected
                                        ? _getMoodColor(mood)
                                        : (isDarkMode
                                            ? Colors.grey.shade700
                                            : Colors.grey.shade300),
                                  ),
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(_getMoodEmoji(mood),
                                      style: const TextStyle(fontSize: 18)),
                                  const SizedBox(width: 8),
                                  Text(mood,
                                      style: const TextStyle(
                                          fontWeight: FontWeight.w600)),
                                ],
                              ),
                            );
                          }).toList(),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 24),

                  // Recent Moods History
                  Text(
                    'Mood History (Last 30 Days)',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: isDarkMode ? Colors.white : Colors.black87,
                    ),
                  ),
                  const SizedBox(height: 16),

                  if (recentMoods.isEmpty)
                    Center(
                      child: Padding(
                        padding: const EdgeInsets.all(40),
                        child: Text(
                          'No mood entries yet.\nStart logging your moods!',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 16,
                            color: Colors.grey.shade500,
                          ),
                        ),
                      ),
                    )
                  else
                    ListView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: recentMoods.length,
                      itemBuilder: (context, index) {
                        final entry = recentMoods[index];
                        final mood = entry.mood;
                        final date = DateTime.parse(entry.date);
                        final formattedDate =
                            DateFormat('MMM dd, yyyy').format(date);

                        return Container(
                          margin: const EdgeInsets.only(bottom: 12),
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: isDarkMode
                                ? const Color(0xFF2D2D2D)
                                : Colors.white,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: _getMoodColor(mood).withOpacity(0.3),
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withOpacity(0.05),
                                blurRadius: 10,
                                offset: const Offset(0, 3),
                              ),
                            ],
                          ),
                          child: Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: _getMoodColor(mood).withOpacity(0.15),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Text(
                                  _getMoodEmoji(mood),
                                  style: const TextStyle(fontSize: 24),
                                ),
                              ),
                              const SizedBox(width: 16),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      mood,
                                      style: TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w600,
                                        color: isDarkMode
                                            ? Colors.white
                                            : Colors.black87,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      formattedDate,
                                      style: TextStyle(
                                        fontSize: 14,
                                        color: Colors.grey.shade500,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                ],
              ),
            ),
    );
  }
}

// --- Level 6: Meal Plan Helper (Standalone) ---

class MealPlanHelper {
  static Future<WeeklyMealPlan?> generateMealPlan() async {
    try {
      final prefs = await SharedPreferences.getInstance();

      // Get profile data
      final name = prefs.getString('name') ?? 'User';
      final age = prefs.getString('age') ?? 'Not set';
      final gender = prefs.getString('gender') ?? 'Not set';
      final weight = prefs.getString('weight') ?? 'Not set';
      final height = prefs.getString('height') ?? 'Not set';
      final goal = prefs.getString('goal') ?? 'Maintain health';
      final activityLevel = prefs.getString('activityLevel') ?? 'Moderate';
      final healthConditions = prefs.getStringList('healthConditions') ?? [];
      final dietaryPreferences =
          prefs.getStringList('dietaryPreferences') ?? [];

      // Check if profile is complete
      if (age == 'Not set' || weight == 'Not set' || height == 'Not set') {
        return null; // Incomplete profile
      }

      // Calculate calorie and macro targets
      final weightNum = double.tryParse(weight) ?? 0;
      final heightNum = double.tryParse(height) ?? 0;
      final ageNum = int.tryParse(age) ?? 0;

      if (weightNum <= 0 || heightNum <= 0 || ageNum <= 0) {
        return null;
      }

      // Calculate BMR
      double bmr;
      if (gender == 'Male') {
        bmr = (10 * weightNum) + (6.25 * heightNum) - (5 * ageNum) + 5;
      } else if (gender == 'Female') {
        bmr = (10 * weightNum) + (6.25 * heightNum) - (5 * ageNum) - 161;
      } else {
        bmr = (10 * weightNum) + (6.25 * heightNum) - (5 * ageNum) - 78;
      }

      // Calculate TDEE
      double tdee;
      switch (activityLevel) {
        case 'Sedentary':
          tdee = bmr * 1.2;
          break;
        case 'Light':
          tdee = bmr * 1.375;
          break;
        case 'Moderate':
          tdee = bmr * 1.55;
          break;
        case 'Active':
          tdee = bmr * 1.725;
          break;
        case 'Very Active':
          tdee = bmr * 1.9;
          break;
        default:
          tdee = bmr * 1.55;
      }

      // Adjust for goal
      double calorieTarget;
      switch (goal) {
        case 'Weight Loss':
          calorieTarget = tdee - 500;
          break;
        case 'Weight Gain':
          calorieTarget = tdee + 500;
          break;
        case 'Muscle Building':
          calorieTarget = tdee + 300;
          break;
        default:
          calorieTarget = tdee;
      }

      // Check for custom goals
      final customCalorieGoal = prefs.getDouble('customCalorieGoal');
      if (customCalorieGoal != null) {
        calorieTarget = customCalorieGoal;
      }

      // Calculate macros
      final proteinGrams = (calorieTarget * 0.25 / 4).round();
      final fatGrams = (calorieTarget * 0.275 / 9).round();
      final carbGrams = (calorieTarget * 0.475 / 4).round();

      // Build Gemini prompt
      final dietType = dietaryPreferences.contains('Vegetarian')
          ? 'Vegetarian'
          : 'Non-Vegetarian';
      final healthInfo =
          healthConditions.isEmpty ? 'None' : healthConditions.join(', ');

      final prompt = '''
You are a professional nutrition expert. Generate a 7-day meal plan for the following profile:

Profile:
- Age: $age years
- Gender: $gender
- Weight: $weight kg
- Height: $height cm
- Goal: $goal
- Activity Level: $activityLevel
- Diet Type: $dietType
- Health Conditions: $healthInfo

Daily Targets:
- Calories: ${calorieTarget.round()} kcal
- Protein: $proteinGrams g
- Fat: $fatGrams g
- Carbs: $carbGrams g

Requirements:
1. Create EXACTLY 7 days in this order: SUNDAY, MONDAY, TUESDAY, WEDNESDAY, THURSDAY, FRIDAY, SATURDAY
2. Each day must have EXACTLY 5 meals: Breakfast, Mid-Morning Snack, Lunch, Evening Snack, Dinner
3. Focus on INDIAN meals and ingredients
4. Respect the diet type ($dietType)
5. Consider health conditions
6. Each meal should list 2-4 specific food items
7. Provide calorie estimate for each meal
8. Total daily calories should be close to ${calorieTarget.round()} kcal

Format your response EXACTLY as follows (no extra text, start with SUNDAY):

SUNDAY
Breakfast: Item1, Item2, Item3 (Calories: 400)
Mid-Morning Snack: Item1, Item2 (Calories: 150)
Lunch: Item1, Item2, Item3 (Calories: 500)
Evening Snack: Item1, Item2 (Calories: 200)
Dinner: Item1, Item2, Item3 (Calories: 450)
Total: 1700

MONDAY
Breakfast: Item1, Item2 (Calories: 380)
...

Continue for all 7 days (Sunday through Saturday).
''';

      // Call gemini-2.0-flash (text model) via HTTP
      final response = await http.post(
        Uri.parse(
            'https://generativelanguage.googleapis.com/v1beta/models/gemini-2.0-flash:generateContent?key=$geminiApiKey'),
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
            'temperature': 0.7,
            'maxOutputTokens': 8000,
          },
        }),
      );

      if (response.statusCode != 200) {
        print('Gemini API error: ${response.statusCode}');
        return null;
      }

      final data = jsonDecode(response.body);
      if (data['candidates'] == null || data['candidates'].isEmpty) {
        print('No candidates in response');
        return null;
      }

      final responseText =
          data['candidates'][0]['content']['parts'][0]['text'] ?? '';

      if (responseText.isEmpty) {
        print('Gemini returned empty response');
        return null;
      }

      print('=== GEMINI MEAL PLAN RESPONSE ===');
      print(responseText);
      print('=== END RESPONSE ===');

      // Parse the response into WeeklyMealPlan
      return _parseMealPlanResponse(responseText);
    } catch (e) {
      print('Error generating meal plan: $e');
      return null;
    }
  }

  static WeeklyMealPlan _parseMealPlanResponse(String response) {
    final days = <MealPlanDay>[];
    final lines = response.split('\n');

    String? currentDay;
    List<MealPlanItem> currentMeals = [];
    double currentTotal = 0;

    // More flexible regex patterns
    final dayPattern = RegExp(
        r'^[\*\-#\s]*(MONDAY|TUESDAY|WEDNESDAY|THURSDAY|FRIDAY|SATURDAY|SUNDAY)[\*\-#\s]*:?\s*$',
        caseSensitive: false);
    final mealPattern = RegExp(
        r'^[\*\-]*\s*(Breakfast|Mid[\s\-]?Morning Snack|Lunch|Evening Snack|Dinner)\s*[:\-]\s*(.+?)\s*[\(\[]?(?:Calories?|Cal)?\s*:?\s*(\d+)[\)\]]?',
        caseSensitive: false);

    print('=== PARSING MEAL PLAN ===');
    print('Total lines: ${lines.length}');

    for (var line in lines) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;

      // Check for day header
      final dayMatch = dayPattern.firstMatch(trimmed);
      if (dayMatch != null) {
        print('✓ Found day: ${dayMatch.group(1)}');
        // Save previous day if exists
        if (currentDay != null && currentMeals.isNotEmpty) {
          days.add(MealPlanDay(
            dayName: currentDay,
            meals: List.from(currentMeals),
            totalCalories: currentTotal,
            createdAt: DateTime.now().toIso8601String(),
          ));
        }
        // Start new day (normalize to uppercase for consistency)
        currentDay = dayMatch.group(1)!.toUpperCase();
        currentMeals = [];
        currentTotal = 0;
        continue;
      }

      // Check for meal line
      final mealMatch = mealPattern.firstMatch(trimmed);
      if (mealMatch != null && currentDay != null) {
        print(
            '  ✓ Found meal: ${mealMatch.group(1)} (${mealMatch.group(3)} cal)');
        // Normalize meal type to proper case
        String mealType = mealMatch.group(1)!;
        // Capitalize properly for consistency
        final lowerMeal = mealType.toLowerCase();
        if (lowerMeal == 'breakfast')
          mealType = 'Breakfast';
        else if (lowerMeal == 'lunch')
          mealType = 'Lunch';
        else if (lowerMeal == 'dinner')
          mealType = 'Dinner';
        else if (lowerMeal.contains('mid'))
          mealType = 'Mid-Morning Snack';
        else if (lowerMeal.contains('evening')) mealType = 'Evening Snack';

        final itemsStr = mealMatch.group(2)!;
        final calories = double.parse(mealMatch.group(3)!);

        final items = itemsStr
            .split(',')
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList();

        currentMeals.add(MealPlanItem(
          mealType: mealType,
          items: items,
          calories: calories,
        ));
        currentTotal += calories;
      }
    }

    // Add last day
    if (currentDay != null && currentMeals.isNotEmpty) {
      days.add(MealPlanDay(
        dayName: currentDay,
        meals: List.from(currentMeals),
        totalCalories: currentTotal,
        createdAt: DateTime.now().toIso8601String(),
      ));
    }

    print('=== PARSING COMPLETE ===');
    print('Total days parsed: ${days.length}');
    for (var day in days) {
      print(
          '${day.dayName}: ${day.meals.length} meals, ${day.totalCalories.toInt()} cal');
    }

    return WeeklyMealPlan(days: days);
  }
}

// --- Level 6: Meal Plan Screens ---

// Meal Plan Generator Page (Entry point)
class MealPlanGeneratorPage extends StatefulWidget {
  const MealPlanGeneratorPage({super.key});

  @override
  State<MealPlanGeneratorPage> createState() => _MealPlanGeneratorPageState();
}

class _MealPlanGeneratorPageState extends State<MealPlanGeneratorPage> {
  bool isGenerating = false;
  bool hasExistingPlan = false;

  @override
  void initState() {
    super.initState();
    _checkExistingPlan();
  }

  Future<void> _checkExistingPlan() async {
    final plan = await DatabaseHelper.instance.loadMealPlan();
    setState(() {
      hasExistingPlan = plan != null && plan.days.isNotEmpty;
    });
  }

  Future<void> _generateNewPlan() async {
    setState(() {
      isGenerating = true;
    });

    // Generate meal plan using MealPlanHelper
    final plan = await MealPlanHelper.generateMealPlan();

    if (plan == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text(
                  'Please complete your profile first (Age, Weight, Height required)')),
        );
      }
      setState(() {
        isGenerating = false;
      });
      return;
    }

    // Save plan to database
    await DatabaseHelper.instance.saveMealPlan(plan);

    if (mounted) {
      setState(() {
        isGenerating = false;
        hasExistingPlan = true;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('✅ Weekly meal plan generated successfully!')),
      );
      // Navigate to weekly view
      Navigator.push(
        context,
        MaterialPageRoute(builder: (context) => const WeeklyMealPlanPage()),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Meal Plan',
            style: TextStyle(fontWeight: FontWeight.bold)),
        elevation: 0,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header Icon
            Container(
              height: 120,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: AppColors.greenGradient,
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(AppRadius.lg),
              ),
              child: const Center(
                child: Icon(
                  Icons.restaurant_menu,
                  size: 64,
                  color: Colors.white,
                ),
              ),
            ),
            const SizedBox(height: 24),

            // Title
            Text(
              'Meal Planning',
              style: AppTextStyles.h2,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),

            // Description
            Text(
              'Get personalized weekly meal plans based on your profile, goals, and dietary preferences.',
              style: AppTextStyles.bodyMedium
                  .copyWith(color: AppColors.textSecondary),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 32),

            // Features List
            _buildFeatureItem(Icons.restaurant, 'Indian cuisine focused'),
            _buildFeatureItem(Icons.favorite, 'Respects health conditions'),
            _buildFeatureItem(Icons.eco, 'Veg/Non-veg options'),
            _buildFeatureItem(
                Icons.track_changes, 'Tailored to your calorie goals'),
            _buildFeatureItem(Icons.calendar_today, '7-day comprehensive plan'),

            const SizedBox(height: 40),

            // Action Buttons
            if (hasExistingPlan) ...[
              ElevatedButton.icon(
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (context) => const WeeklyMealPlanPage()),
                  );
                },
                icon: const Icon(Icons.visibility),
                label: const Text('View Current Plan'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primaryTeal,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  textStyle: AppTextStyles.button,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppRadius.md),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: isGenerating ? null : _generateNewPlan,
                icon: isGenerating
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh),
                label:
                    Text(isGenerating ? 'Generating...' : 'Generate New Plan'),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  textStyle: AppTextStyles.button,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppRadius.md),
                  ),
                ),
              ),
            ] else ...[
              ElevatedButton.icon(
                onPressed: isGenerating ? null : _generateNewPlan,
                icon: isGenerating
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white),
                      )
                    : const Icon(Icons.auto_awesome),
                label: Text(isGenerating
                    ? 'Generating Your Plan...'
                    : 'Generate Weekly Plan'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primaryTeal,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 18),
                  textStyle: AppTextStyles.h4,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppRadius.md),
                  ),
                ),
              ),
            ],

            const SizedBox(height: 24),

            // Info note
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: isDarkMode
                    ? Colors.blue.shade900.withOpacity(0.3)
                    : Colors.blue.shade50,
                borderRadius: BorderRadius.circular(AppRadius.md),
                border: Border.all(
                  color: AppColors.info.withOpacity(0.3),
                  width: 1,
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.info_outline,
                    color: AppColors.info,
                    size: 24,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Generation may take 10-15 seconds. Ensure your profile is complete for best results.',
                      style: AppTextStyles.bodySmall
                          .copyWith(color: AppColors.textPrimary),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFeatureItem(IconData icon, String text) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8.0),
      child: Row(
        children: [
          Icon(icon, color: AppColors.primaryTeal, size: 24),
          const SizedBox(width: 16),
          Expanded(
            child: Text(
              text,
              style: AppTextStyles.bodyMedium,
            ),
          ),
        ],
      ),
    );
  }
}

// Weekly Meal Plan Page (7-day view)
class WeeklyMealPlanPage extends StatefulWidget {
  const WeeklyMealPlanPage({super.key});

  @override
  State<WeeklyMealPlanPage> createState() => _WeeklyMealPlanPageState();
}

class _WeeklyMealPlanPageState extends State<WeeklyMealPlanPage>
    with TickerProviderStateMixin {
  WeeklyMealPlan? weeklyPlan;
  bool isLoading = true;
  int selectedDayIndex = 0;
  late AnimationController _slideController;
  late Animation<Offset> _slideAnimation;
  late AnimationController _fadeController;
  late Animation<double> _fadeAnimation;

  // Fixed day order: SUN -> SAT
  final List<String> dayOrder = [
    'SUNDAY',
    'MONDAY',
    'TUESDAY',
    'WEDNESDAY',
    'THURSDAY',
    'FRIDAY',
    'SATURDAY'
  ];

  @override
  void initState() {
    super.initState();
    _slideController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
    );
    _slideAnimation = Tween<Offset>(
      begin: const Offset(0, 0.1),
      end: Offset.zero,
    ).animate(CurvedAnimation(
      parent: _slideController,
      curve: Curves.easeOut,
    ));

    _fadeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 400),
    );
    _fadeAnimation = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(parent: _fadeController, curve: Curves.easeIn),
    );

    _loadPlan();
  }

  @override
  void dispose() {
    _slideController.dispose();
    _fadeController.dispose();
    super.dispose();
  }

  int _getTodayIndex() {
    final today = DateFormat('EEEE').format(DateTime.now()).toUpperCase();
    return dayOrder.indexOf(today);
  }

  Future<void> _loadPlan() async {
    final plan = await DatabaseHelper.instance.loadMealPlan();
    setState(() {
      weeklyPlan = plan;
      isLoading = false;
      // Set today as default selected day
      if (plan != null && plan.days.isNotEmpty) {
        final todayIndex = _getTodayIndex();
        final todayDayName = todayIndex >= 0 ? dayOrder[todayIndex] : '';

        // Try to find today in the plan
        final todayPlanIndex = plan.days
            .indexWhere((d) => d.dayName.toUpperCase() == todayDayName);

        // Use today if found, otherwise use first available day
        selectedDayIndex = todayPlanIndex >= 0 ? todayPlanIndex : 0;
      } else {
        selectedDayIndex = 0;
      }
    });
    // Trigger animations
    _slideController.forward();
    _fadeController.forward();
  }

  void _changeDay(int newIndex) {
    if (weeklyPlan == null || weeklyPlan!.days.isEmpty) return;
    if (newIndex >= 0 && newIndex < weeklyPlan!.days.length) {
      setState(() {
        selectedDayIndex = newIndex;
      });
      // Reset and replay animations
      _fadeController.reset();
      _fadeController.forward();
    }
  }

  Future<void> _regeneratePlan() async {
    setState(() {
      isLoading = true;
    });

    // Use standalone meal plan generation
    final plan = await MealPlanHelper.generateMealPlan();
    if (plan != null) {
      await DatabaseHelper.instance.saveMealPlan(plan);
      await _loadPlan();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('✅ Weekly plan regenerated!')),
        );
      }
    } else {
      setState(() {
        isLoading = false;
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('❌ Please complete your profile first')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Weekly Meal Plan',
            style: TextStyle(fontWeight: FontWeight.bold)),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Regenerate Plan',
            onPressed: isLoading ? null : _regeneratePlan,
          ),
        ],
        elevation: 0,
      ),
      body: isLoading
          ? const Center(child: CircularProgressIndicator())
          : weeklyPlan == null || weeklyPlan!.days.isEmpty
              ? Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.restaurant_menu,
                          size: 64, color: Colors.grey.shade400),
                      const SizedBox(height: 16),
                      Text(
                        'No meal plan found',
                        style: AppTextStyles.h3
                            .copyWith(color: AppColors.textSecondary),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Generate a plan to get started',
                        style: AppTextStyles.bodyMedium
                            .copyWith(color: AppColors.textTertiary),
                      ),
                    ],
                  ),
                )
              : GestureDetector(
                  onHorizontalDragEnd: (details) {
                    // Swipe left -> next day
                    if (details.primaryVelocity! < -500) {
                      _changeDay(selectedDayIndex + 1);
                    }
                    // Swipe right -> previous day
                    else if (details.primaryVelocity! > 500) {
                      _changeDay(selectedDayIndex - 1);
                    }
                  },
                  child: Column(
                    children: [
                      // Improved Day selector tabs with today highlight
                      Container(
                        height: 70,
                        decoration: BoxDecoration(
                          color: Theme.of(context).brightness == Brightness.dark
                              ? Colors.grey.shade900
                              : Colors.white,
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withOpacity(0.05),
                              blurRadius: 8,
                              offset: const Offset(0, 2),
                            ),
                          ],
                        ),
                        child: ListView.builder(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 12),
                          itemCount: weeklyPlan?.days.length ?? 0,
                          itemBuilder: (context, index) {
                            if (weeklyPlan == null ||
                                index >= weeklyPlan!.days.length) {
                              return const SizedBox.shrink();
                            }

                            final dayPlan = weeklyPlan!.days[index];
                            final dayName = dayPlan.dayName.toUpperCase();
                            final orderIndex = dayOrder.indexOf(dayName);

                            if (orderIndex == -1) {
                              return const SizedBox.shrink();
                            }

                            final isSelected = index == selectedDayIndex;
                            final isToday = orderIndex == _getTodayIndex();

                            return GestureDetector(
                              onTap: () => _changeDay(index),
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 200),
                                margin: const EdgeInsets.only(right: 10),
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 16, vertical: 8),
                                decoration: BoxDecoration(
                                  gradient: isSelected
                                      ? LinearGradient(
                                          colors: AppColors.tealGradient,
                                          begin: Alignment.topLeft,
                                          end: Alignment.bottomRight,
                                        )
                                      : null,
                                  color: isSelected
                                      ? null
                                      : const Color(0xFFF0F0F0),
                                  borderRadius: BorderRadius.circular(12),
                                  border: isToday && !isSelected
                                      ? Border.all(
                                          color: AppColors.primaryTeal,
                                          width: 2)
                                      : null,
                                  boxShadow: isSelected
                                      ? [
                                          BoxShadow(
                                            color: AppColors.primaryTeal
                                                .withOpacity(0.3),
                                            blurRadius: 8,
                                            offset: const Offset(0, 4),
                                          ),
                                        ]
                                      : [],
                                ),
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Text(
                                      dayName.substring(0, 3).toUpperCase(),
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: isSelected
                                            ? FontWeight.bold
                                            : FontWeight.w600,
                                        color: isSelected
                                            ? Colors.white
                                            : (isToday
                                                ? AppColors.primaryTeal
                                                : Colors.grey.shade700),
                                      ),
                                    ),
                                    if (isToday)
                                      Container(
                                        margin: const EdgeInsets.only(top: 4),
                                        height: 4,
                                        width: 4,
                                        decoration: BoxDecoration(
                                          color: isSelected
                                              ? Colors.white
                                              : AppColors.primaryTeal,
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ),

                      // Selected day meal plan with animations
                      Expanded(
                        child: (weeklyPlan != null &&
                                weeklyPlan!.days.isNotEmpty &&
                                selectedDayIndex < weeklyPlan!.days.length)
                            ? FadeTransition(
                                opacity: _fadeAnimation,
                                child: SlideTransition(
                                  position: _slideAnimation,
                                  child: DailyMealPlanView(
                                    dayPlan: weeklyPlan!.days[selectedDayIndex],
                                    fadeAnimation: _fadeAnimation,
                                  ),
                                ),
                              )
                            : Center(
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(Icons.error_outline,
                                        size: 64,
                                        color: Colors.orange.shade400),
                                    const SizedBox(height: 16),
                                    Text(
                                      'Day data not available',
                                      style: AppTextStyles.h3.copyWith(
                                          color: AppColors.textSecondary),
                                    ),
                                    const SizedBox(height: 8),
                                    Text(
                                      'Please regenerate the meal plan',
                                      style: AppTextStyles.bodyMedium.copyWith(
                                          color: AppColors.textTertiary),
                                    ),
                                  ],
                                ),
                              ),
                      ),
                    ],
                  ),
                ),
    );
  }
}

// Daily Meal Plan View (Shows one day's meals)
class DailyMealPlanView extends StatelessWidget {
  final MealPlanDay dayPlan;
  final Animation<double>? fadeAnimation;

  const DailyMealPlanView(
      {super.key, required this.dayPlan, this.fadeAnimation});

  Future<void> _addMealToHistory(
      BuildContext context, MealPlanItem meal) async {
    try {
      final today = DateFormat('yyyy-MM-dd').format(DateTime.now());

      // Simple conversion: use items as description, calories as-is
      // No macros breakdown (keep simple as per requirements)
      await DatabaseHelper.instance.insertMeal({
        'name': '${meal.mealType}: ${meal.items.join(', ')}',
        'calories': meal.calories,
        'protein': meal.calories * 0.25 / 4, // Rough estimate
        'fat': meal.calories * 0.275 / 9,
        'carbs': meal.calories * 0.475 / 4,
        'date': today,
        'meal_type': meal.mealType,
        'portion_size': 100.0,
      });

      // Level 7: Update meal streak
      await DatabaseHelper.instance.updateStreak('meal');

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('✅ ${meal.mealType} added to meal history!')),
      );
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('❌ Error adding meal: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;

    // Calculate macro totals from meal calories (rough estimates)
    double totalProtein = 0;
    double totalCarbs = 0;
    double totalFat = 0;

    for (var meal in dayPlan.meals) {
      totalProtein += meal.calories * 0.25 / 4; // 25% protein
      totalFat += meal.calories * 0.275 / 9; // 27.5% fat
      totalCarbs += meal.calories * 0.475 / 4; // 47.5% carbs
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Enhanced Total calories card with fade animation
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  const Color(0xFF26A69A),
                  const Color(0xFF4DB6AC),
                  const Color(0xFF66BB6A),
                ],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(20),
              boxShadow: [
                BoxShadow(
                  color: AppColors.primaryTeal.withOpacity(0.3),
                  blurRadius: 12,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: Column(
              children: [
                Text(
                  'Total Calories for the Day',
                  style: TextStyle(
                    fontSize: 14,
                    color: Colors.white.withOpacity(0.9),
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  '${dayPlan.totalCalories.round()}',
                  style: const TextStyle(
                    fontSize: 48,
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Text(
                  'kcal',
                  style: TextStyle(
                    fontSize: 16,
                    color: Colors.white.withOpacity(0.8),
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 24),

          // Meals list with staggered animation
          ...dayPlan.meals.asMap().entries.map((entry) {
            final index = entry.key;
            final meal = entry.value;
            return TweenAnimationBuilder<double>(
              duration: Duration(milliseconds: 300 + (index * 100)),
              tween: Tween(begin: 0.0, end: 1.0),
              builder: (context, value, child) {
                return Transform.translate(
                  offset: Offset(0, 20 * (1 - value)),
                  child: Opacity(
                    opacity: value,
                    child: child,
                  ),
                );
              },
              child: _buildMealCard(context, meal, isDarkMode),
            );
          }).toList(),

          const SizedBox(height: 16),

          // Daily Summary Card
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color:
                  isDarkMode ? Colors.grey.shade800 : const Color(0xFFF8F9FA),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: isDarkMode ? Colors.grey.shade700 : Colors.grey.shade300,
                width: 1,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.analytics_outlined,
                      color: AppColors.primaryTeal,
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'Daily Nutrition Summary',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: isDarkMode ? Colors.white : Colors.black87,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    _buildMacroColumn(
                      'Protein',
                      '${totalProtein.round()}g',
                      Colors.orange,
                      isDarkMode,
                    ),
                    _buildMacroColumn(
                      'Carbs',
                      '${totalCarbs.round()}g',
                      Colors.blue,
                      isDarkMode,
                    ),
                    _buildMacroColumn(
                      'Fat',
                      '${totalFat.round()}g',
                      Colors.purple,
                      isDarkMode,
                    ),
                  ],
                ),
              ],
            ),
          ),

          const SizedBox(height: 16),
        ],
      ),
    );
  }

  Widget _buildMacroColumn(
      String label, String value, Color color, bool isDarkMode) {
    return Column(
      children: [
        Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: color.withOpacity(0.1),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(Icons.circle, color: color, size: 12),
        ),
        const SizedBox(height: 8),
        Text(
          value,
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.bold,
            color: isDarkMode ? Colors.white : Colors.black87,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          label,
          style: TextStyle(
            fontSize: 12,
            color: isDarkMode ? Colors.grey.shade400 : Colors.grey.shade600,
          ),
        ),
      ],
    );
  }

  Widget _buildMealCard(
      BuildContext context, MealPlanItem meal, bool isDarkMode) {
    IconData mealIcon;
    Color mealColor;

    // Enhanced meal type detection with better icon mapping
    if (meal.mealType.toLowerCase().contains('breakfast')) {
      mealIcon = Icons.free_breakfast_rounded;
      mealColor = const Color(0xFFFF9800); // Orange
    } else if (meal.mealType.toLowerCase().contains('lunch')) {
      mealIcon = Icons.lunch_dining_rounded;
      mealColor = const Color(0xFF2196F3); // Blue
    } else if (meal.mealType.toLowerCase().contains('dinner')) {
      mealIcon = Icons.dinner_dining_rounded;
      mealColor = const Color(0xFF9C27B0); // Purple
    } else if (meal.mealType.toLowerCase().contains('snack')) {
      mealIcon = Icons.coffee_rounded;
      mealColor = const Color(0xFF795548); // Brown
    } else {
      mealIcon = Icons.restaurant_menu_rounded;
      mealColor = Colors.grey;
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: isDarkMode ? Colors.grey.shade800 : Colors.white,
        borderRadius: BorderRadius.circular(18),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(isDarkMode ? 0.2 : 0.08),
            blurRadius: 12,
            offset: const Offset(0, 4),
            spreadRadius: 0,
          ),
          BoxShadow(
            color: Colors.black.withOpacity(isDarkMode ? 0.1 : 0.03),
            blurRadius: 6,
            offset: const Offset(0, 2),
            spreadRadius: 0,
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              // Meal icon with enhanced styling
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: mealColor.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: mealColor.withOpacity(0.2),
                    width: 1.5,
                  ),
                ),
                child: Icon(mealIcon, color: mealColor, size: 26),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      meal.mealType,
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: isDarkMode ? Colors.white : Colors.black87,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${meal.calories.round()} kcal',
                      style: TextStyle(
                        fontSize: 13,
                        color: isDarkMode
                            ? Colors.grey.shade400
                            : Colors.grey.shade600,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
              // Improved circular add button
              Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: AppColors.tealGradient,
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.primaryTeal.withOpacity(0.3),
                      blurRadius: 8,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    onTap: () => _addMealToHistory(context, meal),
                    borderRadius: BorderRadius.circular(24),
                    child: const Padding(
                      padding: EdgeInsets.all(10),
                      child: Icon(
                        Icons.add_rounded,
                        color: Colors.white,
                        size: 24,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Divider(
            color: isDarkMode ? Colors.grey.shade700 : Colors.grey.shade300,
            height: 1,
          ),
          const SizedBox(height: 14),
          // Meal items with improved spacing
          ...meal.items.map((item) {
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    margin: const EdgeInsets.only(top: 8),
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: mealColor.withOpacity(0.6),
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      item,
                      style: TextStyle(
                        fontSize: 15,
                        height: 1.5,
                        color: isDarkMode
                            ? Colors.grey.shade300
                            : Colors.grey.shade800,
                      ),
                    ),
                  ),
                ],
              ),
            );
          }).toList(),
        ],
      ),
    );
  }
}

// --- LEVEL 7: WEIGHT TRACKING PAGE ---
class WeightTrackingPage extends StatefulWidget {
  const WeightTrackingPage({super.key});

  @override
  State<WeightTrackingPage> createState() => _WeightTrackingPageState();
}

class _WeightTrackingPageState extends State<WeightTrackingPage> {
  final TextEditingController _weightController = TextEditingController();
  List<WeightEntry> weightHistory = [];
  Map<String, dynamic> stats = {'current': 0.0, 'highest': 0.0, 'lowest': 0.0};
  bool isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    final history = await DatabaseHelper.instance.getWeightHistory();
    final weightStats = await DatabaseHelper.instance.getWeightStats();
    setState(() {
      weightHistory = history;
      stats = weightStats;
      isLoading = false;
    });
  }

  Future<void> _saveWeight() async {
    final weight = double.tryParse(_weightController.text);
    if (weight == null || weight <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter a valid weight')),
      );
      return;
    }

    // Calculate BMI if height is available
    final prefs = await SharedPreferences.getInstance();
    final heightStr = prefs.getString('height') ?? '';
    double? bmi;
    if (heightStr.isNotEmpty && heightStr != 'Not set') {
      final height = double.tryParse(heightStr);
      if (height != null && height > 0) {
        bmi = weight / ((height / 100) * (height / 100)); // BMI formula
      }
    }

    final entry = WeightEntry(
      weight: weight,
      date: DateFormat('yyyy-MM-dd').format(DateTime.now()),
      bmi: bmi,
    );

    await DatabaseHelper.instance.insertWeight(entry);
    _weightController.clear();
    _loadData();

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('✅ Weight recorded!')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDarkMode = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Weight Tracking',
            style: TextStyle(fontWeight: FontWeight.bold)),
        elevation: 0,
      ),
      body: isLoading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Input Card
                  Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(colors: AppColors.tealGradient),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Column(
                      children: [
                        Text(
                          'Record Your Weight',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(height: 16),
                        TextField(
                          controller: _weightController,
                          keyboardType:
                              TextInputType.numberWithOptions(decimal: true),
                          style: const TextStyle(color: Colors.white),
                          decoration: InputDecoration(
                            hintText: 'Enter weight (kg)',
                            hintStyle: TextStyle(color: Colors.white70),
                            filled: true,
                            fillColor: Colors.white.withOpacity(0.2),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide.none,
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        ElevatedButton(
                          onPressed: _saveWeight,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.white,
                            foregroundColor: AppColors.primaryTeal,
                            padding: const EdgeInsets.symmetric(
                                vertical: 14, horizontal: 32),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          child: const Text('Save Weight',
                              style: TextStyle(fontWeight: FontWeight.bold)),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 24),

                  // Stats Row
                  Row(
                    children: [
                      Expanded(
                          child: _buildStatCard(
                              'Current',
                              '${stats['current'].toStringAsFixed(1)} kg',
                              Colors.blue,
                              isDarkMode)),
                      const SizedBox(width: 12),
                      Expanded(
                          child: _buildStatCard(
                              'Highest',
                              '${stats['highest'].toStringAsFixed(1)} kg',
                              Colors.orange,
                              isDarkMode)),
                      const SizedBox(width: 12),
                      Expanded(
                          child: _buildStatCard(
                              'Lowest',
                              '${stats['lowest'].toStringAsFixed(1)} kg',
                              Colors.green,
                              isDarkMode)),
                    ],
                  ),

                  const SizedBox(height: 24),

                  // Chart
                  if (weightHistory.isNotEmpty) ...[
                    Text(
                      'Weight Progress',
                      style:
                          TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 16),
                    Container(
                      height: 200,
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: isDarkMode ? Colors.grey.shade800 : Colors.white,
                        borderRadius: BorderRadius.circular(16),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withOpacity(0.05),
                            blurRadius: 10,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: LineChart(
                        LineChartData(
                          gridData: FlGridData(show: false),
                          titlesData: FlTitlesData(show: false),
                          borderData: FlBorderData(show: false),
                          lineBarsData: [
                            LineChartBarData(
                              spots: weightHistory.reversed
                                  .take(10)
                                  .toList()
                                  .asMap()
                                  .entries
                                  .map((e) {
                                return FlSpot(e.key.toDouble(), e.value.weight);
                              }).toList(),
                              isCurved: true,
                              color: AppColors.primaryTeal,
                              barWidth: 3,
                              dotData: FlDotData(show: true),
                              belowBarData: BarAreaData(
                                show: true,
                                color: AppColors.primaryTeal.withOpacity(0.2),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 24),
                  ],

                  // History List
                  Text(
                    'Weight History',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 12),
                  ...weightHistory.take(10).map((entry) {
                    return Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: isDarkMode ? Colors.grey.shade800 : Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: isDarkMode
                              ? Colors.grey.shade700
                              : Colors.grey.shade200,
                        ),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${entry.weight.toStringAsFixed(1)} kg',
                                style: TextStyle(
                                    fontSize: 16, fontWeight: FontWeight.bold),
                              ),
                              if (entry.bmi != null)
                                Text(
                                  'BMI: ${entry.bmi!.toStringAsFixed(1)}',
                                  style: TextStyle(
                                      fontSize: 12, color: Colors.grey),
                                ),
                            ],
                          ),
                          Text(
                            DateFormat('MMM dd, yyyy')
                                .format(DateTime.parse(entry.date)),
                            style: TextStyle(color: Colors.grey),
                          ),
                        ],
                      ),
                    );
                  }).toList(),
                ],
              ),
            ),
    );
  }

  Widget _buildStatCard(String label, String value, Color color, bool isDark) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDark ? Colors.grey.shade800 : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withOpacity(0.3), width: 2),
      ),
      child: Column(
        children: [
          Text(label, style: TextStyle(fontSize: 12, color: Colors.grey)),
          const SizedBox(height: 8),
          Text(value,
              style: TextStyle(
                  fontSize: 14, fontWeight: FontWeight.bold, color: color)),
        ],
      ),
    );
  }
}

// --- LEVEL 7: NOTIFICATION SETTINGS PAGE ---
class NotificationSettingsPage extends StatefulWidget {
  const NotificationSettingsPage({super.key});

  @override
  State<NotificationSettingsPage> createState() =>
      _NotificationSettingsPageState();
}

class _NotificationSettingsPageState extends State<NotificationSettingsPage>
    with SingleTickerProviderStateMixin {
  bool waterReminder = false;
  int waterInterval = 2;
  bool waterTestMode = false;
  bool mealReminder = false;
  TimeOfDay breakfastTime = const TimeOfDay(hour: 8, minute: 0);
  TimeOfDay lunchTime = const TimeOfDay(hour: 13, minute: 0);
  TimeOfDay dinnerTime = const TimeOfDay(hour: 19, minute: 0);
  bool sleepReminder = false;
  TimeOfDay sleepTime = const TimeOfDay(hour: 22, minute: 0);
  bool windDownReminder = false;
  late AnimationController _animationController;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _animationController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
    );
    _loadSettings();
  }

  @override
  void dispose() {
    _animationController.dispose();
    super.dispose();
  }

  Future<void> _loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      waterReminder = prefs.getBool('waterReminderEnabled') ?? false;
      waterInterval = prefs.getInt('waterInterval') ?? 2;
      waterTestMode = prefs.getBool('waterTestMode') ?? false;
      mealReminder = prefs.getBool('mealReminderEnabled') ?? false;
      sleepReminder = prefs.getBool('sleepReminderEnabled') ?? false;
      windDownReminder = prefs.getBool('windDownReminder') ?? false;

      // Load meal times
      final bHour = prefs.getInt('breakfastHour') ?? 8;
      final bMin = prefs.getInt('breakfastMin') ?? 0;
      breakfastTime = TimeOfDay(hour: bHour, minute: bMin);

      final lHour = prefs.getInt('lunchHour') ?? 13;
      final lMin = prefs.getInt('lunchMin') ?? 0;
      lunchTime = TimeOfDay(hour: lHour, minute: lMin);

      final dHour = prefs.getInt('dinnerHour') ?? 19;
      final dMin = prefs.getInt('dinnerMin') ?? 0;
      dinnerTime = TimeOfDay(hour: dHour, minute: dMin);

      // Load sleep time
      final sHour = prefs.getInt('sleepHour') ?? 22;
      final sMin = prefs.getInt('sleepMin') ?? 0;
      sleepTime = TimeOfDay(hour: sHour, minute: sMin);
    });
  }

  Future<void> _saveSettings() async {
    setState(() => _isSaving = true);
    _animationController.forward();

    try {
      print('Save: start');
      final prefs = await SharedPreferences.getInstance();

      // Save all settings
      await prefs.setBool('waterReminderEnabled', waterReminder);
      await prefs.setInt('waterInterval', waterInterval);
      await prefs.setBool('waterTestMode', waterTestMode);
      await prefs.setBool('mealReminderEnabled', mealReminder);
      await prefs.setBool('sleepReminderEnabled', sleepReminder);
      await prefs.setBool('windDownReminder', windDownReminder);

      // Save meal times
      await prefs.setInt('breakfastHour', breakfastTime.hour);
      await prefs.setInt('breakfastMin', breakfastTime.minute);
      await prefs.setInt('lunchHour', lunchTime.hour);
      await prefs.setInt('lunchMin', lunchTime.minute);
      await prefs.setInt('dinnerHour', dinnerTime.hour);
      await prefs.setInt('dinnerMin', dinnerTime.minute);

      // Save sleep time
      await prefs.setInt('sleepHour', sleepTime.hour);
      await prefs.setInt('sleepMin', sleepTime.minute);

      print('Save: canceling existing notifications');
      // Cancel all existing notifications first
      await NotificationService.instance.cancelAll();

      // Schedule new notifications based on settings
      if (waterReminder) {
        print('Save: scheduling water reminder');
        if (waterTestMode) {
          await NotificationService.instance.scheduleWaterTestReminder();
        } else {
          await NotificationService.instance
              .scheduleWaterReminder(waterInterval);
        }
      }

      if (mealReminder) {
        print('Save: scheduling meal reminders');
        await NotificationService.instance.scheduleMealReminder('breakfast',
            '${breakfastTime.hour}:${breakfastTime.minute.toString().padLeft(2, '0')}');
        await NotificationService.instance.scheduleMealReminder('lunch',
            '${lunchTime.hour}:${lunchTime.minute.toString().padLeft(2, '0')}');
        await NotificationService.instance.scheduleMealReminder('dinner',
            '${dinnerTime.hour}:${dinnerTime.minute.toString().padLeft(2, '0')}');
      }

      if (sleepReminder) {
        print('Save: scheduling sleep reminder');
        await NotificationService.instance.scheduleSleepReminder(
          '${sleepTime.hour}:${sleepTime.minute.toString().padLeft(2, '0')}',
          windDownReminder,
        );
      }

      print('Save: completed');
      await Future.delayed(const Duration(milliseconds: 500));

      if (mounted) {
        _animationController.reverse();

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: const [
                Icon(Icons.check_circle, color: Colors.white),
                SizedBox(width: 12),
                Text('✅ Reminders saved successfully!'),
              ],
            ),
            backgroundColor: AppColors.success,
            behavior: SnackBarBehavior.floating,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
        );
      }
    } catch (e, stackTrace) {
      print('SAVE ERROR: $e');
      print('Stack trace: $stackTrace');

      if (mounted) {
        _animationController.reverse();

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: const [
                Icon(Icons.error_outline, color: Colors.white),
                SizedBox(width: 12),
                Text('Failed to save reminders. Please try again.'),
              ],
            ),
            backgroundColor: Colors.red,
            behavior: SnackBarBehavior.floating,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  Future<void> _selectTime(BuildContext context, String type) async {
    TimeOfDay? picked;
    TimeOfDay initialTime;

    if (type == 'breakfast') {
      initialTime = breakfastTime;
    } else if (type == 'lunch') {
      initialTime = lunchTime;
    } else if (type == 'dinner') {
      initialTime = dinnerTime;
    } else {
      initialTime = sleepTime;
    }

    picked = await showTimePicker(
      context: context,
      initialTime: initialTime,
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: ColorScheme.light(
              primary: AppColors.primaryTeal,
              onPrimary: Colors.white,
            ),
          ),
          child: child!,
        );
      },
    );

    if (picked != null) {
      setState(() {
        if (type == 'breakfast') {
          breakfastTime = picked!;
        } else if (type == 'lunch') {
          lunchTime = picked!;
        } else if (type == 'dinner') {
          dinnerTime = picked!;
        } else {
          sleepTime = picked!;
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFB),
      appBar: AppBar(
        title: const Text('Reminders & Alerts',
            style: TextStyle(fontWeight: FontWeight.bold)),
        elevation: 0,
        flexibleSpace: Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [
                AppColors.primaryTeal.withValues(alpha: 0.1),
                Colors.transparent
              ],
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
            ),
          ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          // Permissions Info Card
          Container(
            padding: const EdgeInsets.all(16),
            margin: const EdgeInsets.only(bottom: 16),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  Colors.blue.withValues(alpha: 0.1),
                  Colors.indigo.withValues(alpha: 0.05)
                ],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Colors.blue.withValues(alpha: 0.3)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.blue.withValues(alpha: 0.2),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Icons.info_outline,
                          color: Colors.blue, size: 24),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Notification Permissions',
                            style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.bold,
                                color: Colors.blue),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Tap buttons below to test notifications and request permissions.',
                            style: TextStyle(
                                fontSize: 12,
                                color: Colors.grey[700],
                                height: 1.4),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: () async {
                          await NotificationService.instance
                              .sendTestNotification();
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text(
                                    'Test notification sent! Check your notification panel.'),
                                backgroundColor: Colors.green,
                                duration: Duration(seconds: 3),
                              ),
                            );
                          }
                        },
                        icon: const Icon(Icons.notification_add, size: 18),
                        label: const Text('Test Now',
                            style: TextStyle(fontSize: 13)),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.green,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10)),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: () async {
                          final granted = await NotificationService.instance
                              .requestPermissions();
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(granted
                                    ? '✅ Permissions granted!'
                                    : '⚠️ Please enable in Settings'),
                                backgroundColor:
                                    granted ? Colors.green : Colors.orange,
                                duration: const Duration(seconds: 3),
                              ),
                            );
                          }
                        },
                        icon: const Icon(Icons.security, size: 18),
                        label: const Text('Permissions',
                            style: TextStyle(fontSize: 13)),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.blue,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10)),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          // Header Section
          Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  AppColors.primaryTeal.withValues(alpha: 0.1),
                  AppColors.primaryGreen.withValues(alpha: 0.05)
                ],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                  color: AppColors.primaryTeal.withValues(alpha: 0.2)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        gradient:
                            LinearGradient(colors: AppColors.tealGradient),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Icons.notifications_active,
                          color: Colors.white, size: 24),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Stay Consistent',
                            style: TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.bold,
                                color: Color(0xFF1A1A1A)),
                          ),
                          Text(
                            'Set reminders for healthy habits',
                            style: TextStyle(
                                fontSize: 14, color: Colors.grey[600]),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),

          // Water Reminder Card
          _buildReminderCard(
            title: 'Water Reminder',
            subtitle: 'Stay hydrated throughout the day',
            icon: Icons.water_drop,
            iconColor: Colors.white,
            gradientColors: [const Color(0xFF4ECDC4), const Color(0xFF44A08D)],
            isEnabled: waterReminder,
            onToggle: (val) => setState(() => waterReminder = val),
            child: waterReminder
                ? Column(
                    children: [
                      const SizedBox(height: 16),
                      const Divider(),
                      const SizedBox(height: 16),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text('Interval:',
                              style: TextStyle(
                                  fontSize: 14, fontWeight: FontWeight.w600)),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 6),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.9),
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                  color: const Color(0xFF4ECDC4)
                                      .withValues(alpha: 0.3)),
                            ),
                            child: Text(
                              waterTestMode
                                  ? 'Test Mode'
                                  : 'Every $waterInterval hours',
                              style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.bold,
                                  color: Color(0xFF00897B)),
                            ),
                          ),
                        ],
                      ),
                      if (!waterTestMode) ...[
                        const SizedBox(height: 12),
                        SliderTheme(
                          data: SliderThemeData(
                            activeTrackColor: const Color(0xFF4ECDC4),
                            inactiveTrackColor: Colors.grey.shade200,
                            thumbColor: const Color(0xFF00897B),
                            overlayColor:
                                const Color(0xFF4ECDC4).withValues(alpha: 0.2),
                          ),
                          child: Slider(
                            value: waterInterval.toDouble(),
                            min: 1,
                            max: 4,
                            divisions: 3,
                            label: '$waterInterval hours',
                            onChanged: (val) =>
                                setState(() => waterInterval = val.toInt()),
                          ),
                        ),
                      ],
                      const SizedBox(height: 16),
                      InkWell(
                        onTap: () =>
                            setState(() => waterTestMode = !waterTestMode),
                        child: Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: waterTestMode
                                ? const Color(0xFF4ECDC4)
                                    .withValues(alpha: 0.15)
                                : Colors.white.withValues(alpha: 0.5),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: waterTestMode
                                  ? const Color(0xFF4ECDC4)
                                  : Colors.grey.shade300,
                              width: waterTestMode ? 2 : 1,
                            ),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                waterTestMode
                                    ? Icons.check_circle
                                    : Icons.circle_outlined,
                                color: waterTestMode
                                    ? const Color(0xFF00897B)
                                    : Colors.grey,
                                size: 20,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text(
                                      'Test in 1 minute (for demo)',
                                      style: TextStyle(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600),
                                    ),
                                    Text(
                                      'Single test reminder to show your guide',
                                      style: TextStyle(
                                          fontSize: 11,
                                          color: Colors.grey[600],
                                          fontStyle: FontStyle.italic),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  )
                : null,
          ),
          const SizedBox(height: 16),

          // Meal Logging Card
          _buildReminderCard(
            title: 'Meal Logging Reminder',
            subtitle: 'Remind me to log my meals',
            icon: Icons.restaurant_menu,
            iconColor: Colors.white,
            gradientColors: [const Color(0xFFFFB75E), const Color(0xFFED8F03)],
            isEnabled: mealReminder,
            onToggle: (val) => setState(() => mealReminder = val),
            child: mealReminder
                ? Column(
                    children: [
                      const SizedBox(height: 16),
                      const Divider(),
                      const SizedBox(height: 16),
                      _buildMealTimeRow('Breakfast', Icons.wb_sunny,
                          breakfastTime, 'breakfast'),
                      const SizedBox(height: 12),
                      _buildMealTimeRow(
                          'Lunch', Icons.wb_sunny_outlined, lunchTime, 'lunch'),
                      const SizedBox(height: 12),
                      _buildMealTimeRow(
                          'Dinner', Icons.nights_stay, dinnerTime, 'dinner'),
                    ],
                  )
                : null,
          ),
          const SizedBox(height: 16),

          // Sleep Reminder Card
          _buildReminderCard(
            title: 'Sleep Reminder',
            subtitle: 'Set your daily bedtime reminder',
            icon: Icons.bedtime,
            iconColor: Colors.white,
            gradientColors: [const Color(0xFF667EEA), const Color(0xFF764BA2)],
            isEnabled: sleepReminder,
            onToggle: (val) => setState(() => sleepReminder = val),
            child: sleepReminder
                ? Column(
                    children: [
                      const SizedBox(height: 16),
                      const Divider(),
                      const SizedBox(height: 16),
                      InkWell(
                        onTap: () => _selectTime(context, 'sleep'),
                        child: Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.9),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: Colors.grey.shade200),
                          ),
                          child: Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(8),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF667EEA)
                                      .withValues(alpha: 0.1),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: const Icon(Icons.access_time,
                                    color: Color(0xFF667EEA)),
                              ),
                              const SizedBox(width: 12),
                              const Expanded(
                                child: Text('Bedtime',
                                    style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w600)),
                              ),
                              Text(
                                sleepTime.format(context),
                                style: const TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.bold,
                                    color: Color(0xFF667EEA)),
                              ),
                              const SizedBox(width: 8),
                              const Icon(Icons.arrow_forward_ios,
                                  size: 14, color: Colors.grey),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      InkWell(
                        onTap: () => setState(
                            () => windDownReminder = !windDownReminder),
                        child: Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: windDownReminder
                                ? const Color(0xFF667EEA).withValues(alpha: 0.1)
                                : Colors.white.withValues(alpha: 0.5),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: windDownReminder
                                  ? const Color(0xFF667EEA)
                                  : Colors.grey.shade300,
                              width: windDownReminder ? 2 : 1,
                            ),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                windDownReminder
                                    ? Icons.check_circle
                                    : Icons.circle_outlined,
                                color: windDownReminder
                                    ? const Color(0xFF667EEA)
                                    : Colors.grey,
                                size: 20,
                              ),
                              const SizedBox(width: 12),
                              const Expanded(
                                child: Text(
                                  'Wind-down reminder (1 hour before)',
                                  style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  )
                : null,
          ),
          const SizedBox(height: 32),

          // Save Button
          AnimatedContainer(
            duration: const Duration(milliseconds: 300),
            child: ElevatedButton(
              onPressed: _isSaving ? null : _saveSettings,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primaryTeal,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 18),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16)),
                elevation: 4,
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (_isSaving) ...[
                    const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                          color: Colors.white, strokeWidth: 2),
                    ),
                    const SizedBox(width: 12),
                    const Text('Saving...',
                        style: TextStyle(
                            fontSize: 16, fontWeight: FontWeight.bold)),
                  ] else ...[
                    const Icon(Icons.save, size: 20),
                    const SizedBox(width: 8),
                    const Text('Save Reminders',
                        style: TextStyle(
                            fontSize: 16, fontWeight: FontWeight.bold)),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildReminderCard({
    required String title,
    required String subtitle,
    required IconData icon,
    required Color iconColor,
    required List<Color> gradientColors,
    required bool isEnabled,
    required Function(bool) onToggle,
    Widget? child,
  }) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 300),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: gradientColors
              .map((c) => c.withValues(alpha: isEnabled ? 0.15 : 0.08))
              .toList(),
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: gradientColors[0].withValues(alpha: isEnabled ? 0.4 : 0.2),
          width: isEnabled ? 2 : 1,
        ),
        boxShadow: [
          if (isEnabled)
            BoxShadow(
              color: gradientColors[0].withValues(alpha: 0.2),
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                      colors: isEnabled
                          ? gradientColors
                          : [Colors.grey, Colors.grey.shade400]),
                  shape: BoxShape.circle,
                  boxShadow: [
                    if (isEnabled)
                      BoxShadow(
                        color: gradientColors[0].withValues(alpha: 0.4),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                  ],
                ),
                child: Icon(icon, color: iconColor, size: 22),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF1A1A1A)),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(fontSize: 12, color: Colors.grey[600]),
                    ),
                  ],
                ),
              ),
              Transform.scale(
                scale: 1.1,
                child: Switch(
                  value: isEnabled,
                  onChanged: onToggle,
                  activeColor: gradientColors[0],
                  activeTrackColor: gradientColors[0].withValues(alpha: 0.5),
                ),
              ),
            ],
          ),
          if (child != null) child,
        ],
      ),
    );
  }

  Widget _buildMealTimeRow(
      String label, IconData icon, TimeOfDay time, String type) {
    return InkWell(
      onTap: () => _selectTime(context, type),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.9),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Colors.grey.shade200),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: const Color(0xFFFFB75E).withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(icon, color: const Color(0xFFED8F03), size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(label,
                  style: const TextStyle(
                      fontSize: 14, fontWeight: FontWeight.w600)),
            ),
            Text(
              time.format(context),
              style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFFED8F03)),
            ),
            const SizedBox(width: 8),
            const Icon(Icons.arrow_forward_ios, size: 14, color: Colors.grey),
          ],
        ),
      ),
    );
  }
}

// --- Analytics Page ---
class AnalyticsPage extends StatefulWidget {
  const AnalyticsPage({super.key});

  @override
  State<AnalyticsPage> createState() => _AnalyticsPageState();
}

class _AnalyticsPageState extends State<AnalyticsPage> {
  List<Map<String, dynamic>> weekData = [];
  bool isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadWeekData();
  }

  Future<void> _loadWeekData() async {
    // Generate last 7 days (including today)
    final now = DateTime.now();
    List<Map<String, dynamic>> last7Days = [];

    for (int i = 6; i >= 0; i--) {
      final date = now.subtract(Duration(days: i));
      final dateStr = DateFormat('yyyy-MM-dd').format(date);

      // Get totals for this specific day
      final dayTotals = await DatabaseHelper.instance.getDailyTotals(dateStr);

      last7Days.add({
        'date': dateStr,
        'calories': dayTotals['calories'] ?? 0,
        'protein': dayTotals['protein'] ?? 0,
        'fat': dayTotals['fat'] ?? 0,
        'carbs': dayTotals['carbs'] ?? 0,
      });
    }

    if (mounted) {
      setState(() {
        weekData = last7Days;
        isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Analytics')),
      body: isLoading
          ? const Center(child: CircularProgressIndicator())
          : weekData.isEmpty
              ? const Center(child: Text('No data yet. Start logging meals!'))
              : SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('7-Day Calorie Trend',
                          style: TextStyle(
                              fontSize: 20, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 16),
                      Container(
                        height: 250,
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: LineChart(
                          LineChartData(
                            gridData: FlGridData(
                              show: true,
                              drawVerticalLine: true,
                              drawHorizontalLine: true,
                              horizontalInterval: 500,
                              getDrawingHorizontalLine: (value) {
                                return FlLine(
                                  color: Colors.grey.withOpacity(0.2),
                                  strokeWidth: 1,
                                  dashArray: [5, 5],
                                );
                              },
                              getDrawingVerticalLine: (value) {
                                return FlLine(
                                  color: Colors.grey.withOpacity(0.2),
                                  strokeWidth: 1,
                                  dashArray: [5, 5],
                                );
                              },
                            ),
                            titlesData: FlTitlesData(
                              leftTitles: const AxisTitles(
                                  sideTitles: SideTitles(showTitles: false)),
                              rightTitles: const AxisTitles(
                                  sideTitles: SideTitles(showTitles: false)),
                              topTitles: const AxisTitles(
                                  sideTitles: SideTitles(showTitles: false)),
                              bottomTitles: AxisTitles(
                                sideTitles: SideTitles(
                                  showTitles: true,
                                  interval: 1,
                                  reservedSize: 30,
                                  getTitlesWidget: (value, meta) {
                                    final index = value.toInt();
                                    if (index >= 0 && index < weekData.length) {
                                      final date = DateTime.parse(
                                          weekData[index]['date']);
                                      return Padding(
                                        padding:
                                            const EdgeInsets.only(top: 8.0),
                                        child: Text(
                                          DateFormat('E').format(date),
                                          style: const TextStyle(fontSize: 12),
                                        ),
                                      );
                                    }
                                    return const SizedBox.shrink();
                                  },
                                ),
                              ),
                            ),
                            borderData: FlBorderData(show: false),
                            lineTouchData: LineTouchData(
                              enabled: true,
                              touchTooltipData: LineTouchTooltipData(
                                getTooltipItems: (touchedSpots) {
                                  return touchedSpots.map((spot) {
                                    return LineTooltipItem(
                                      '${spot.y.round()} kcal',
                                      const TextStyle(
                                        color: Colors.white,
                                        fontWeight: FontWeight.bold,
                                        fontSize: 14,
                                      ),
                                    );
                                  }).toList();
                                },
                              ),
                            ),
                            lineBarsData: [
                              LineChartBarData(
                                spots: weekData
                                    .asMap()
                                    .entries
                                    .map((e) => FlSpot(
                                        e.key.toDouble(), e.value['calories']!))
                                    .toList(),
                                isCurved: true,
                                curveSmoothness: 0.35,
                                color: const Color(0xFF00897B),
                                barWidth: 4,
                                dotData: FlDotData(
                                  show: true,
                                  getDotPainter:
                                      (spot, percent, barData, index) {
                                    return FlDotCirclePainter(
                                      radius: 6,
                                      color: Colors.white,
                                      strokeWidth: 3,
                                      strokeColor: const Color(0xFF00897B),
                                    );
                                  },
                                ),
                                belowBarData: BarAreaData(
                                  show: true,
                                  gradient: LinearGradient(
                                    colors: [
                                      const Color(0xFF00897B).withOpacity(0.3),
                                      const Color(0xFF00897B).withOpacity(0.05),
                                    ],
                                    begin: Alignment.topCenter,
                                    end: Alignment.bottomCenter,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 32),

                      // Level 3: Weekly Summary Card
                      _buildWeeklySummaryCard(),
                      const SizedBox(height: 32),

                      // Level 3: Macro Distribution Pie Chart
                      _buildMacroPieChart(),
                      const SizedBox(height: 32),

                      // Level 2: Weekly Goals Comparison
                      FutureBuilder<Map<String, dynamic>>(
                        future: _getWeeklyGoalsComparison(),
                        builder: (context, snapshot) {
                          if (!snapshot.hasData) {
                            return const SizedBox.shrink();
                          }

                          final data = snapshot.data!;
                          final avgCalories = data['avgCalories'] as double;
                          final goalCalories = data['goalCalories'] as double;
                          final status = data['status'] as String;
                          final statusColor = data['color'] as Color;
                          final trend = data['trend'] as String;

                          return Container(
                            padding: const EdgeInsets.all(20),
                            decoration: BoxDecoration(
                              color: statusColor.withOpacity(0.1),
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: statusColor.withOpacity(0.3),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    const Text('Weekly Goal Progress',
                                        style: TextStyle(
                                            fontSize: 18,
                                            fontWeight: FontWeight.bold)),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 12, vertical: 6),
                                      decoration: BoxDecoration(
                                        color: statusColor.withOpacity(0.2),
                                        borderRadius: BorderRadius.circular(20),
                                      ),
                                      child: Text(
                                        '$trend $status',
                                        style: TextStyle(
                                          color: statusColor,
                                          fontWeight: FontWeight.w600,
                                          fontSize: 12,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 16),
                                Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text('Average Daily',
                                            style: TextStyle(
                                                fontSize: 12,
                                                color: Colors.grey[600])),
                                        Text(
                                          '${avgCalories.round()} kcal',
                                          style: TextStyle(
                                            fontSize: 24,
                                            fontWeight: FontWeight.bold,
                                            color: statusColor,
                                          ),
                                        ),
                                      ],
                                    ),
                                    Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.end,
                                      children: [
                                        Text('Daily Goal',
                                            style: TextStyle(
                                                fontSize: 12,
                                                color: Colors.grey[600])),
                                        Text(
                                          '${goalCalories.round()} kcal',
                                          style: const TextStyle(
                                            fontSize: 24,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                      const SizedBox(height: 32),

                      const Text('Average Daily Intake',
                          style: TextStyle(
                              fontSize: 20, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 16),
                      _buildAverageTile(
                          'Calories',
                          _calculateAverage('calories'),
                          'kcal',
                          Icons.local_fire_department_rounded),
                      _buildAverageTile('Protein', _calculateAverage('protein'),
                          'g', Icons.fitness_center_rounded),
                      _buildAverageTile('Carbs', _calculateAverage('carbs'),
                          'g', Icons.grain_rounded),
                      _buildAverageTile('Fat', _calculateAverage('fat'), 'g',
                          Icons.water_drop_rounded),
                    ],
                  ),
                ),
    );
  }

  double _calculateAverage(String nutrient) {
    if (weekData.isEmpty) return 0;
    double total = weekData.fold(0, (sum, day) => sum + day[nutrient]!);
    return total / weekData.length;
  }

  // Level 2: Weekly goals comparison
  Future<Map<String, dynamic>> _getWeeklyGoalsComparison() async {
    final prefs = await SharedPreferences.getInstance();

    // Calculate BMR-based calorie goal (same as HomePage)
    final weight = double.tryParse(prefs.getString('weight') ?? '') ?? 0;
    final height = double.tryParse(prefs.getString('height') ?? '') ?? 0;
    final age = int.tryParse(prefs.getString('age') ?? '') ?? 0;
    final gender = prefs.getString('gender') ?? 'Prefer not to say';
    final activityLevel = prefs.getString('activityLevel') ?? 'Moderate';
    final goal = prefs.getString('goal') ?? 'Maintain health';

    double goalCalories = 2000; // Default
    if (weight > 0 && height > 0 && age > 0) {
      // BMR calculation
      double bmr;
      if (gender == 'Male') {
        bmr = (10 * weight) + (6.25 * height) - (5 * age) + 5;
      } else if (gender == 'Female') {
        bmr = (10 * weight) + (6.25 * height) - (5 * age) - 161;
      } else {
        bmr = (10 * weight) + (6.25 * height) - (5 * age) - 78;
      }

      // Activity multiplier
      double tdee;
      switch (activityLevel) {
        case 'Sedentary':
          tdee = bmr * 1.2;
          break;
        case 'Light':
          tdee = bmr * 1.375;
          break;
        case 'Moderate':
          tdee = bmr * 1.55;
          break;
        case 'Active':
          tdee = bmr * 1.725;
          break;
        case 'Very Active':
          tdee = bmr * 1.9;
          break;
        default:
          tdee = bmr * 1.55;
      }

      // Goal adjustment
      switch (goal) {
        case 'Weight Loss':
          goalCalories = tdee - 500;
          break;
        case 'Weight Gain':
          goalCalories = tdee + 500;
          break;
        case 'Muscle Building':
          goalCalories = tdee + 300;
          break;
        default:
          goalCalories = tdee;
      }
    }

    final avgCalories = _calculateAverage('calories');
    final percentage = avgCalories / goalCalories;

    String status;
    Color color;
    String trend;

    if (percentage < 0.8) {
      status = 'Deficit';
      color = Colors.orange;
      trend = '⬇️';
    } else if (percentage < 0.95) {
      status = 'Slightly Low';
      color = const Color(0xFF00897B);
      trend = '➡️';
    } else if (percentage <= 1.05) {
      status = 'On Track';
      color = Colors.green;
      trend = '✓';
    } else if (percentage <= 1.15) {
      status = 'Slightly High';
      color = Colors.orange;
      trend = '⬆️';
    } else {
      status = 'Over Goal';
      color = Colors.red;
      trend = '⚠️';
    }

    return {
      'avgCalories': avgCalories,
      'goalCalories': goalCalories,
      'status': status,
      'color': color,
      'trend': trend,
    };
  }

  Widget _buildAverageTile(
      String label, double value, String unit, IconData icon) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(icon, color: const Color(0xFF00897B)),
          const SizedBox(width: 16),
          Expanded(
              child: Text(label,
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.w600))),
          Text('${value.toStringAsFixed(1)} $unit',
              style:
                  const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        ],
      ),
    );
  }

  // Level 3: Weekly Summary Card
  Widget _buildWeeklySummaryCard() {
    if (weekData.isEmpty) return const SizedBox.shrink();

    final calories = weekData.map((d) => d['calories'] as double).toList();
    final maxDay =
        weekData[calories.indexOf(calories.reduce((a, b) => a > b ? a : b))];
    final minDay =
        weekData[calories.indexOf(calories.reduce((a, b) => a < b ? a : b))];
    final avgCalories = calories.reduce((a, b) => a + b) / calories.length;
    final totalMeals = weekData.length * 3; // Approximate

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            const Color(0xFF00897B).withOpacity(0.1),
            const Color(0xFF4ECDC4).withOpacity(0.1),
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: const Color(0xFF00897B).withOpacity(0.2),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: const Color(0xFF00897B).withOpacity(0.2),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(Icons.insights_rounded,
                    color: Color(0xFF00897B), size: 24),
              ),
              const SizedBox(width: 12),
              const Text('Weekly Summary',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            ],
          ),
          const SizedBox(height: 20),
          Row(
            children: [
              Expanded(
                child: _buildSummaryItem(
                  '⬆️',
                  'Highest',
                  '${maxDay['calories'].round()} kcal',
                  DateFormat('E').format(DateTime.parse(maxDay['date'])),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _buildSummaryItem(
                  '⬇️',
                  'Lowest',
                  '${minDay['calories'].round()} kcal',
                  DateFormat('E').format(DateTime.parse(minDay['date'])),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _buildSummaryItem(
                  '📊',
                  'Average',
                  '${avgCalories.round()} kcal',
                  'per day',
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _buildSummaryItem(
                  '🍽️',
                  'Meals',
                  '$totalMeals+',
                  'this week',
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSummaryItem(
      String emoji, String label, String value, String subtitle) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(emoji, style: const TextStyle(fontSize: 16)),
              const SizedBox(width: 6),
              Text(label,
                  style: TextStyle(fontSize: 12, color: Colors.grey[600])),
            ],
          ),
          const SizedBox(height: 6),
          Text(value,
              style:
                  const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          Text(subtitle,
              style: TextStyle(fontSize: 11, color: Colors.grey[500])),
        ],
      ),
    );
  }

  // Level 3: Macro Distribution Pie Chart
  Widget _buildMacroPieChart() {
    if (weekData.isEmpty) return const SizedBox.shrink();

    final avgProtein = _calculateAverage('protein');
    final avgCarbs = _calculateAverage('carbs');
    final avgFat = _calculateAverage('fat');

    final proteinCals = avgProtein * 4;
    final carbsCals = avgCarbs * 4;
    final fatCals = avgFat * 9;
    final totalCals = proteinCals + carbsCals + fatCals;

    final proteinPercent = totalCals > 0 ? (proteinCals / totalCals * 100) : 0;
    final carbsPercent = totalCals > 0 ? (carbsCals / totalCals * 100) : 0;
    final fatPercent = totalCals > 0 ? (fatCals / totalCals * 100) : 0;

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Macro Distribution',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          const SizedBox(height: 20),
          // Pie Chart centered
          Center(
            child: SizedBox(
              height: 200,
              width: 200,
              child: PieChart(
                PieChartData(
                  sectionsSpace: 3,
                  centerSpaceRadius: 55,
                  sections: [
                    PieChartSectionData(
                      value: proteinPercent.toDouble(),
                      color: const Color(0xFF4ECDC4),
                      title: '${proteinPercent.round()}%',
                      radius: 55,
                      titleStyle: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                      ),
                    ),
                    PieChartSectionData(
                      value: carbsPercent.toDouble(),
                      color: const Color(0xFFFFD93D),
                      title: '${carbsPercent.round()}%',
                      radius: 55,
                      titleStyle: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                      ),
                    ),
                    PieChartSectionData(
                      value: fatPercent.toDouble(),
                      color: const Color(0xFFFF6B6B),
                      title: '${fatPercent.round()}%',
                      radius: 55,
                      titleStyle: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 24),
          // Legend below chart
          _buildMacroLegend(
            '💪 Protein',
            '${avgProtein.round()}g',
            const Color(0xFF4ECDC4),
          ),
          const SizedBox(height: 12),
          _buildMacroLegend(
            '🌾 Carbs',
            '${avgCarbs.round()}g',
            const Color(0xFFFFD93D),
          ),
          const SizedBox(height: 12),
          _buildMacroLegend(
            '🥑 Fat',
            '${avgFat.round()}g',
            const Color(0xFFFF6B6B),
          ),
        ],
      ),
    );
  }

  Widget _buildMacroLegend(String label, String value, Color color) {
    return Row(
      children: [
        Container(
          width: 16,
          height: 16,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(label, style: const TextStyle(fontSize: 14)),
        ),
        Text(value,
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
      ],
    );
  }
}

// --- Health Monitoring Dashboard (Functional) ---
class HealthMonitoringDashboard extends StatefulWidget {
  const HealthMonitoringDashboard({super.key});

  @override
  State<HealthMonitoringDashboard> createState() =>
      _HealthMonitoringDashboardState();
}

class _HealthMonitoringDashboardState extends State<HealthMonitoringDashboard> {
  RiskAssessment? latestAssessment;
  VitalReading? latestVitals;
  List<HealthAlert> unreadAlerts = [];
  bool isLoading = true;
  String userId = 'user';
  PatientProfile? patientProfile;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    final prefs = await SharedPreferences.getInstance();
    userId = prefs.getString('name') ?? 'user';

    final assessment =
        await DatabaseHelper.instance.getLatestRiskAssessment(userId);
    final vitals = await DatabaseHelper.instance.getLatestVital(userId);
    final alerts = await DatabaseHelper.instance.getUnreadAlerts(userId);

    PatientProfile? profile;
    if (!kIsWeb) {
      try {
        profile = await DatabaseHelper.instance.getPatientProfile();
      } catch (e) {
        print('Error loading patient profile: $e');
      }
    }

    if (mounted) {
      setState(() {
        latestAssessment = assessment;
        latestVitals = vitals;
        unreadAlerts = alerts;
        patientProfile = profile;
        isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.backgroundLight,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded,
              color: AppColors.textPrimary),
          onPressed: () => Navigator.pop(context),
        ),
        title: const Text(
          'Health Monitoring',
          style: TextStyle(
            color: AppColors.textPrimary,
            fontSize: 20,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () async {
          await Navigator.push(
            context,
            MaterialPageRoute(builder: (context) => const EnterVitalsScreen()),
          );
          _loadData();
        },
        backgroundColor: const Color(0xFFE91E63),
        icon: const Icon(Icons.add_rounded),
        label: const Text('Add Vitals'),
      ),
      body: isLoading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Patient Info Card
                  if (patientProfile != null)
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            const Color(0xFFE91E63).withOpacity(0.1),
                            const Color(0xFFF06292).withOpacity(0.05),
                          ],
                        ),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: const Color(0xFFE91E63).withOpacity(0.3),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(8),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFE91E63),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: const Icon(
                                  Icons.person_rounded,
                                  color: Colors.white,
                                  size: 20,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      patientProfile!.patientName,
                                      style: const TextStyle(
                                        fontSize: 18,
                                        fontWeight: FontWeight.bold,
                                        color: AppColors.textPrimary,
                                      ),
                                    ),
                                    Text(
                                      'ID: ${patientProfile!.patientId}',
                                      style: TextStyle(
                                        fontSize: 14,
                                        color: Colors.grey.shade700,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          if (patientProfile!.roomNumber != null ||
                              patientProfile!.bedNumber != null) ...[
                            const SizedBox(height: 12),
                            Row(
                              children: [
                                if (patientProfile!.roomNumber != null) ...[
                                  Icon(Icons.meeting_room_rounded,
                                      size: 16, color: Colors.grey.shade600),
                                  const SizedBox(width: 4),
                                  Text(
                                    'Room ${patientProfile!.roomNumber}',
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: Colors.grey.shade700,
                                    ),
                                  ),
                                  const SizedBox(width: 16),
                                ],
                                if (patientProfile!.bedNumber != null) ...[
                                  Icon(Icons.bed_rounded,
                                      size: 16, color: Colors.grey.shade600),
                                  const SizedBox(width: 4),
                                  Text(
                                    'Bed ${patientProfile!.bedNumber}',
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: Colors.grey.shade700,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                  if (patientProfile != null) const SizedBox(height: 20),

                  // Disclaimer
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Colors.blue.shade50,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: Colors.blue.shade200),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.info_outline_rounded,
                            color: Colors.blue.shade700, size: 24),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            'This system provides early risk indicators and is not a medical diagnosis. Consult a healthcare provider for medical advice.',
                            style: TextStyle(
                              fontSize: 13,
                              color: Colors.blue.shade900,
                              height: 1.4,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),

                  // Risk Status Card (simplified for hot reload)
                  if (latestAssessment != null)
                    Container(
                      padding: const EdgeInsets.all(24),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [Color(0xFFE91E63), Color(0xFFF06292)],
                        ),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Column(
                        children: [
                          const Icon(Icons.monitor_heart_rounded,
                              size: 64, color: Colors.white),
                          const SizedBox(height: 16),
                          Text(
                            'Risk Level: ${latestAssessment!.severityLevel}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 24,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Score: ${latestAssessment!.riskScore.toInt()}/100',
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 16,
                            ),
                          ),
                        ],
                      ),
                    )
                  else
                    Container(
                      padding: const EdgeInsets.all(24),
                      decoration: BoxDecoration(
                        color: Colors.grey.shade100,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Column(
                        children: [
                          Icon(Icons.health_and_safety_outlined,
                              size: 64, color: Colors.grey.shade400),
                          const SizedBox(height: 16),
                          const Text(
                            'No Health Data Yet',
                            style: TextStyle(
                                fontSize: 18, fontWeight: FontWeight.bold),
                          ),
                          const SizedBox(height: 8),
                          const Text(
                            'Add your first vital readings to start monitoring',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: AppColors.textSecondary),
                          ),
                        ],
                      ),
                    ),

                  // Vital Status Breakdown Section
                  if (latestVitals != null) ...[
                    const SizedBox(height: 24),
                    const Text(
                      'Vital Status Breakdown',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 16),
                    ...VitalStatusAnalyzer.analyzeAllVitals(latestVitals!)
                        .map(
                            (vitalStatus) => _buildVitalStatusCard(vitalStatus))
                        .toList(),
                  ],

                  const SizedBox(height: 80), // Space for FAB
                ],
              ),
            ),
    );
  }

  Widget _buildVitalStatusCard(VitalStatus status) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: status.statusColor.withOpacity(0.3),
          width: 2,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.05),
            blurRadius: 4,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              // Status indicator dot
              Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(
                  color: status.statusColor,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 12),
              // Vital name
              Expanded(
                child: Text(
                  status.name,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
              // Status badge
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                decoration: BoxDecoration(
                  color: status.statusColor.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  status.status,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: status.statusColor,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          // User value - stacked vertically
          if (status.userValue != null) ...[
            Row(
              children: [
                Text(
                  'Your value: ',
                  style: TextStyle(
                    fontSize: 14,
                    color: Colors.grey.shade600,
                  ),
                ),
                Text(
                  status.userValue!,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: status.statusColor,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
          ],
          // Normal range - separate row
          Row(
            children: [
              Text(
                'Normal: ',
                style: TextStyle(
                  fontSize: 14,
                  color: Colors.grey.shade600,
                ),
              ),
              Text(
                status.normalRange,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: AppColors.textSecondary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          // Explanation
          Text(
            status.explanation,
            style: TextStyle(
              fontSize: 13,
              color: Colors.grey.shade700,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }
}

// --- ENTER VITALS SCREEN ---

class EnterVitalsScreen extends StatefulWidget {
  const EnterVitalsScreen({super.key});

  @override
  State<EnterVitalsScreen> createState() => _EnterVitalsScreenState();
}

class _EnterVitalsScreenState extends State<EnterVitalsScreen> {
  final _formKey = GlobalKey<FormState>();
  final _heartRateController = TextEditingController();
  final _systolicBPController = TextEditingController();
  final _diastolicBPController = TextEditingController();
  final _bloodSugarController = TextEditingController();
  final _temperatureController = TextEditingController();
  final _spo2Controller = TextEditingController();
  bool _isSaving = false;

  @override
  void dispose() {
    _heartRateController.dispose();
    _systolicBPController.dispose();
    _diastolicBPController.dispose();
    _bloodSugarController.dispose();
    _temperatureController.dispose();
    _spo2Controller.dispose();
    super.dispose();
  }

  Future<void> _saveVitals() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() => _isSaving = true);

    try {
      final prefs = await SharedPreferences.getInstance();
      final userId = prefs.getString('name') ?? 'user';

      // Create vital reading
      final vital = VitalReading(
        userId: userId,
        timestamp: DateTime.now().toIso8601String(),
        heartRate: _heartRateController.text.isNotEmpty
            ? int.parse(_heartRateController.text)
            : null,
        systolicBP: _systolicBPController.text.isNotEmpty
            ? int.parse(_systolicBPController.text)
            : null,
        diastolicBP: _diastolicBPController.text.isNotEmpty
            ? int.parse(_diastolicBPController.text)
            : null,
        bloodSugar: _bloodSugarController.text.isNotEmpty
            ? double.parse(_bloodSugarController.text)
            : null,
        temperature: _temperatureController.text.isNotEmpty
            ? double.parse(_temperatureController.text)
            : null,
        spo2: _spo2Controller.text.isNotEmpty
            ? int.parse(_spo2Controller.text)
            : null,
      );

      // Save vital reading
      await DatabaseHelper.instance.insertVitalReading(vital);

      // === TREND-BASED AI RISK TRIAGE AGENT (GEMINI-POWERED) ===
      // Follows: OBSERVE → REMEMBER → ANALYZE → DECIDE → ACT
      print('🤖 === CHECKING AI AGENT PREREQUISITES ===');
      if (vital.heartRate != null &&
          vital.systolicBP != null &&
          vital.diastolicBP != null &&
          vital.bloodSugar != null &&
          vital.temperature != null &&
          vital.spo2 != null) {
        print('🤖 ✅ All vitals present');

        // Get Gemini API key from environment
        final geminiApiKey = dotenv.env['GEMINI_API_KEY'] ?? '';
        print('🤖 Gemini API Key present: ${geminiApiKey.isNotEmpty}');

        if (geminiApiKey.isNotEmpty) {
          print('🤖 === STARTING AI AGENT EVALUATION ===');

          // STEP 1: OBSERVE - Create vital snapshot
          final snapshot = VitalSnapshot.fromVitalReading(vital);
          final patientName = prefs.getString('name') ?? 'Patient';
          final patientAge = prefs.getInt('age') ?? 45;
          final healthConditions =
              prefs.getStringList('healthConditions') ?? [];

          print('🤖 Patient: $patientName, Age: $patientAge');

          // STEP 2-4: REMEMBER, ANALYZE, DECIDE - Call agent
          final agentDecision = await GeminiRiskTriageAgent.evaluate(
            currentSnapshot: snapshot,
            patientName: patientName,
            patientAge: patientAge,
            knownConditions: healthConditions,
            geminiApiKey: geminiApiKey,
          );

          // Save agent assessment to database
          final agentAssessment = RiskAssessment(
            userId: userId,
            timestamp: DateTime.now().toIso8601String(),
            riskScore: (agentDecision.riskProbability * 100),
            severityLevel: agentDecision.state.displayName,
            detectedRisks: [agentDecision.explanation],
            aiExplanation: agentDecision.explanation,
          );
          await DatabaseHelper.instance.insertRiskAssessment(agentAssessment);

          // STEP 5: ACT - AUTONOMOUS ACTION (NO MANUAL CONFIRMATION)
          // Agent decides and acts independently
          if (agentDecision.shouldAlert && !agentDecision.alertSuppressed) {
            print('🤖 ========================================');
            print('🤖 AGENT AUTONOMOUS ACTION TRIGGERED');
            print('🤖 State: ${agentDecision.state}');
            print('🤖 Should Alert: ${agentDecision.shouldAlert}');
            print('🤖 Alert Suppressed: ${agentDecision.alertSuppressed}');
            print('🤖 ========================================');

            // AUTONOMOUS: Both Deteriorating and Critical send email automatically
            if (agentDecision.state == PatientState.deteriorating ||
                agentDecision.state == PatientState.critical) {
              print('🤖 Condition MET: State is ${agentDecision.state}');

              // Show notification to user (informative, not asking permission)
              if (mounted) {
                final isEmergency =
                    agentDecision.state == PatientState.critical;
                print('🤖 Showing notification SnackBar...');
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Row(
                      children: [
                        Icon(
                          isEmergency ? Icons.emergency : Icons.psychology,
                          color: Colors.white,
                        ),
                        SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            isEmergency
                                ? '🚨 Critical! AI Agent alerting doctor immediately...'
                                : '⚠️ Deterioration detected. AI Agent alerting doctor...',
                          ),
                        ),
                      ],
                    ),
                    backgroundColor: isEmergency ? Colors.red : Colors.orange,
                    duration: Duration(seconds: 3),
                  ),
                );
              }

              // Automatically send email (AUTONOMOUS ACTION)
              print('🤖 Loading patient profile for email...');
              final patientProfile =
                  await DatabaseHelper.instance.getPatientProfile();

              print('🤖 Patient Profile: ${patientProfile?.patientName}');
              print('🤖 Doctor Email: ${patientProfile?.doctorEmail}');

              if (patientProfile != null &&
                  patientProfile.doctorEmail != null &&
                  patientProfile.doctorEmail!.isNotEmpty) {
                print('🤖 ✅ Patient profile and email validated');
                print('🤖 📧 Calling EmailAlertService.sendDoctorAlert()...');

                final emailResult = await EmailAlertService.sendDoctorAlert(
                  patientProfile: patientProfile,
                  vitals: vital,
                  riskAssessment: agentAssessment,
                  abnormalVitals: [],
                );

                print('🤖 📧 Email Result - Success: ${emailResult.success}');
                print(
                    '🤖 📧 Email Result - Error: ${emailResult.errorMessage}');

                if (emailResult.success && mounted) {
                  // Reset agent memory to start fresh cycle
                  print('🤖 ♻️ Resetting agent memory for next cycle');
                  GeminiRiskTriageAgent.clearMemory();

                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                          ' AI Agent alert sent to ${patientProfile.doctorEmail}'),
                      backgroundColor: Colors.green,
                      duration: Duration(seconds: 4),
                    ),
                  );
                } else if (!emailResult.success && mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        'Email failed: ${emailResult.errorMessage}',
                      ),
                      backgroundColor: Colors.red,
                      duration: Duration(seconds: 4),
                    ),
                  );
                }
              } else {
                print(
                    '🤖 ❌ FAILED: Patient profile or doctor email is missing!');
                print('🤖    Profile null: ${patientProfile == null}');
                print(
                    '🤖    Email null: ${patientProfile?.doctorEmail == null}');
                print(
                    '🤖    Email empty: ${patientProfile?.doctorEmail?.isEmpty}');

                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content:
                          Text('❌ Doctor email not configured in profile!'),
                      backgroundColor: Colors.red,
                      duration: Duration(seconds: 4),
                    ),
                  );
                }
              }
            } else {
              print('🤖 State is ${agentDecision.state} - No email needed');
            }
          } else {
            print('🤖 Alert conditions NOT met:');
            print('🤖    shouldAlert: ${agentDecision.shouldAlert}');
            print('🤖    alertSuppressed: ${agentDecision.alertSuppressed}');
          }

          // Show agent analysis result to user (informational only)
          if (mounted) {
            await _showAgentResultDialog(agentDecision);
          }
        }
      }
      // === END AUTONOMOUS AI AGENT ===

      // Load user profile for risk assessment
      final userProfile = UserProfile(
        name: userId,
        goal: prefs.getString('goal') ?? 'maintain',
        dietaryPreferences: [],
        healthConditions: [],
      );

      // Get recent vitals for trend analysis
      final recentVitals =
          await DatabaseHelper.instance.getRecentVitals(userId, 7);

      // Evaluate risk immediately
      final assessment = await RiskMonitoringEngine.evaluateRisk(
        currentVitals: vital,
        recentHistory: recentVitals,
        userProfile: userProfile,
      );

      // Generate AI explanation if needed
      if (assessment.severityLevel != 'Low') {
        final recentAssessments =
            await DatabaseHelper.instance.getRecentRiskAssessments(userId, 3);
        final aiExplanation = await RiskMonitoringEngine.generateAIExplanation(
          currentAssessment: assessment,
          recentHistory: recentAssessments,
        );
        final assessmentWithAI = RiskAssessment(
          userId: assessment.userId,
          timestamp: assessment.timestamp,
          riskScore: assessment.riskScore,
          severityLevel: assessment.severityLevel,
          detectedRisks: assessment.detectedRisks,
          aiExplanation: aiExplanation,
        );
        await DatabaseHelper.instance.insertRiskAssessment(assessmentWithAI);
      } else {
        await DatabaseHelper.instance.insertRiskAssessment(assessment);
      }

      // Create alerts if severity is Medium or higher
      if (assessment.severityLevel == 'Medium' ||
          assessment.severityLevel == 'High' ||
          assessment.severityLevel == 'Critical') {
        // Check if we should show alert (not shown in last 24 hours)
        final shouldShow = await DatabaseHelper.instance
            .shouldShowAlert(userId, assessment.severityLevel);
        if (shouldShow) {
          final alert = HealthAlert(
            userId: userId,
            timestamp: DateTime.now().toIso8601String(),
            alertType: assessment.severityLevel,
            severity: assessment.severityLevel,
            message: assessment.detectedRisks.first,
            lastShownTime: DateTime.now().toIso8601String(),
          );
          await DatabaseHelper.instance.insertHealthAlert(alert);
        }
      }

      // === OLD ABNORMAL VITALS DETECTION (DISABLED) ===
      // This has been replaced by the autonomous AI Risk Triage Agent above
      // which analyzes trends and sends emails automatically without confirmation

      /* DISABLED - Old manual confirmation dialog
      final vitalStatuses = VitalStatusAnalyzer.analyzeAllVitals(vital);
      final abnormalVitals = vitalStatuses
          .where((v) => v.status == 'Warning' || v.status == 'Critical')
          .toList();

      if (abnormalVitals.isNotEmpty && mounted) {
        // Show confirmation dialog for email notification
        final shouldNotify = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Row(
              children: [
                Icon(Icons.warning_amber_rounded, color: Colors.orange),
                SizedBox(width: 8),
                Text('Abnormal Vitals Detected'),
              ],
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'The following vitals are outside the normal range:',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                SizedBox(height: 8),
                ...abnormalVitals.map(
                  (v) => Padding(
                    padding: EdgeInsets.only(left: 8, bottom: 4),
                    child: Row(
                      children: [
                        Icon(
                          Icons.circle,
                          size: 8,
                          color: v.status == 'Critical'
                              ? Colors.red
                              : Colors.orange,
                        ),
                        SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '${v.name}: ${v.status}',
                            style: TextStyle(fontSize: 14),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                SizedBox(height: 16),
                Text(
                  'Would you like to notify your doctor via email?',
                  style: TextStyle(fontSize: 14),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text('Not Now'),
              ),
              ElevatedButton.icon(
                onPressed: () => Navigator.pop(context, true),
                icon: Icon(Icons.email),
                label: Text('Notify Doctor'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.blue,
                  foregroundColor: Colors.white,
                ),
              ),
            ],
          ),
        );

        if (shouldNotify == true && mounted) {
          // Load patient profile to get doctor email
          final patientProfile =
              await DatabaseHelper.instance.getPatientProfile();

          if (patientProfile == null ||
              patientProfile.doctorEmail == null ||
              patientProfile.doctorEmail!.isEmpty) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  'Please set your doctor\'s email in the Profile page first.',
                ),
                backgroundColor: Colors.orange,
                action: SnackBarAction(
                  label: 'Go to Profile',
                  textColor: Colors.white,
                  onPressed: () {
                    Navigator.pop(context);
                    // User can navigate to profile from bottom nav
                  },
                ),
              ),
            );
          } else {
            // Send email notification with improved error handling
            try {
              // Show loading indicator
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Row(
                      children: [
                        SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            valueColor:
                                AlwaysStoppedAnimation<Color>(Colors.white),
                          ),
                        ),
                        SizedBox(width: 12),
                        Text('Sending email to doctor...'),
                      ],
                    ),
                    duration: Duration(seconds: 30),
                    backgroundColor: Colors.blue,
                  ),
                );
              }

              final emailResult = await EmailAlertService.sendDoctorAlert(
                patientProfile: patientProfile,
                vitals: vital,
                riskAssessment: assessment,
                abnormalVitals: abnormalVitals,
              );

              // Clear loading message
              if (mounted) {
                ScaffoldMessenger.of(context).clearSnackBars();
              }

              if (emailResult.success && mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Row(
                      children: [
                        Icon(Icons.check_circle, color: Colors.white),
                        SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Doctor has been notified successfully via email to ${patientProfile.doctorEmail}',
                          ),
                        ),
                      ],
                    ),
                    backgroundColor: Colors.green,
                    duration: Duration(seconds: 5),
                    action: SnackBarAction(
                      label: 'OK',
                      textColor: Colors.white,
                      onPressed: () {},
                    ),
                  ),
                );
              } else if (mounted) {
                // Determine icon and message based on error type
                IconData errorIcon = Icons.error_outline;
                Color errorColor = Colors.red;

                if (emailResult.errorType ==
                    EmailErrorType.configurationError) {
                  errorIcon = Icons.settings_outlined;
                } else if (emailResult.errorType ==
                        EmailErrorType.quotaExceeded ||
                    emailResult.errorType == EmailErrorType.timeout) {
                  errorIcon = Icons.schedule_outlined;
                  errorColor = Colors.orange;
                } else if (emailResult.errorType ==
                    EmailErrorType.networkError) {
                  errorIcon = Icons.wifi_off_outlined;
                }

                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(errorIcon, color: Colors.white),
                            SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Email Send Failed',
                                style: TextStyle(fontWeight: FontWeight.bold),
                              ),
                            ),
                          ],
                        ),
                        SizedBox(height: 4),
                        Text(
                          emailResult.getUserFriendlyMessage(),
                          style: TextStyle(fontSize: 13),
                        ),
                        if (emailResult.errorType ==
                                EmailErrorType.configurationError ||
                            emailResult.errorType ==
                                EmailErrorType.quotaExceeded)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              'Technical: ${emailResult.errorMessage}',
                              style: TextStyle(
                                fontSize: 11,
                                fontStyle: FontStyle.italic,
                              ),
                            ),
                          ),
                      ],
                    ),
                    backgroundColor: errorColor,
                    duration: Duration(seconds: 6),
                    action: SnackBarAction(
                      label: 'RETRY',
                      textColor: Colors.white,
                      onPressed: () async {
                        // Retry sending
                        final retryResult =
                            await EmailAlertService.sendDoctorAlert(
                          patientProfile: patientProfile,
                          vitals: vital,
                          riskAssessment: assessment,
                          abnormalVitals: abnormalVitals,
                        );

                        if (retryResult.success && mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content:
                                  Text('Email sent successfully on retry!'),
                              backgroundColor: Colors.green,
                            ),
                          );
                        }
                      },
                    ),
                  ),
                );
              }
            } catch (e) {
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Unexpected Error',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                        SizedBox(height: 4),
                        Text('Error: $e', style: TextStyle(fontSize: 12)),
                      ],
                    ),
                    backgroundColor: Colors.red,
                    duration: Duration(seconds: 5),
                  ),
                );
              }
            }
          }
        }
      }
      */ // End of disabled old dialog

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content:
                Text('Vitals saved! Risk level: ${assessment.severityLevel}'),
            backgroundColor: assessment.severityLevel == 'Low'
                ? Colors.green
                : Colors.orange,
          ),
        );
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Error saving vitals: $e'),
              backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isSaving = false);
      }
    }
  }

  /// Show agent result dialog with trend indicators
  Future<void> _showAgentResultDialog(AgentDecision decision) async {
    final color = decision.state.color;
    final memory = AgentMemory.instance;

    return showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: Row(
          children: [
            Container(
              padding: EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: color.withOpacity(0.2),
                shape: BoxShape.circle,
              ),
              child: Icon(Icons.psychology, color: color, size: 28),
            ),
            SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'AI Agent Analysis',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                  Text(
                    'Analyzed last ${memory.count} readings',
                    style: TextStyle(
                        fontSize: 12,
                        color: Colors.grey[600],
                        fontWeight: FontWeight.normal),
                  ),
                ],
              ),
            ),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Status Badge
              Container(
                padding: EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                decoration: BoxDecoration(
                  color: color.withOpacity(0.15),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: color.withOpacity(0.4), width: 1.5),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      decision.state.emoji,
                      style: TextStyle(fontSize: 20),
                    ),
                    SizedBox(width: 8),
                    Text(
                      decision.state.displayName,
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.bold,
                        color: color,
                      ),
                    ),
                  ],
                ),
              ),
              SizedBox(height: 16),

              // Risk Level
              Row(
                children: [
                  Icon(Icons.analytics_outlined,
                      size: 18, color: Colors.grey[700]),
                  SizedBox(width: 8),
                  Text(
                    'Risk Level: ',
                    style: TextStyle(fontSize: 14, color: Colors.grey[700]),
                  ),
                  Text(
                    '${(decision.riskProbability * 100).toStringAsFixed(1)}%',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                      color: color,
                    ),
                  ),
                ],
              ),
              SizedBox(height: 16),

              // Trend Summary
              if (memory.hasEnoughHistory()) ...[
                Container(
                  padding: EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.blue.shade50,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.trending_up,
                          size: 20, color: Colors.blue[700]),
                      SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Trend Analysis',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                                color: Colors.blue[900],
                              ),
                            ),
                            SizedBox(height: 4),
                            Text(
                              memory.getTrendSummary(),
                              style: TextStyle(
                                  fontSize: 13, color: Colors.blue[800]),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(height: 16),
              ],

              // Explanation
              Text(
                'AI Reasoning:',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                  color: Colors.grey[800],
                ),
              ),
              SizedBox(height: 6),
              Container(
                padding: EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.grey[100],
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.grey[300]!),
                ),
                child: Text(
                  decision.explanation,
                  style: TextStyle(
                      fontSize: 14, height: 1.5, color: Colors.grey[800]),
                ),
              ),

              // Alert Status
              if (decision.shouldAlert || decision.alertSuppressed) ...[
                SizedBox(height: 16),
                Container(
                  padding: EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: decision.shouldAlert
                        ? Colors.orange.shade50
                        : Colors.green.shade50,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        decision.shouldAlert
                            ? Icons.notification_important
                            : Icons.check_circle,
                        size: 18,
                        color:
                            decision.shouldAlert ? Colors.orange : Colors.green,
                      ),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          decision.alertStatus,
                          style: TextStyle(fontSize: 13),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text('Understood'),
          ),
        ],
      ),
    );
  }

  /// Show alert confirmation dialog for deteriorating state
  Future<bool?> _showAlertConfirmationDialog(AgentDecision decision) async {
    return showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Row(
          children: [
            Icon(Icons.warning_amber_rounded, color: Colors.orange, size: 30),
            SizedBox(width: 12),
            Expanded(child: Text('AI Alert Recommendation')),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'The AI agent detected:',
              style: TextStyle(fontSize: 14, color: Colors.grey[700]),
            ),
            SizedBox(height: 8),
            Container(
              padding: EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.orange.shade50,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.orange.shade200),
              ),
              child: Text(
                '${decision.state.emoji} ${decision.state.displayName}',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                  color: decision.state.color,
                ),
              ),
            ),
            SizedBox(height: 16),
            Text(
              decision.explanation,
              style: TextStyle(fontSize: 14, height: 1.4),
            ),
            if (AgentMemory.instance.hasEnoughHistory()) ...[
              SizedBox(height: 14),
              Container(
                padding: EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.blue.shade50,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Row(
                  children: [
                    Icon(Icons.trending_up, size: 16, color: Colors.blue),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '📊 ${AgentMemory.instance.getTrendSummary()}',
                        style: TextStyle(fontSize: 12, color: Colors.blue[800]),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            SizedBox(height: 18),
            Text(
              'Would you like to notify your doctor?',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text('Not Now'),
          ),
          ElevatedButton.icon(
            onPressed: () => Navigator.pop(context, true),
            icon: Icon(Icons.email),
            label: Text('Notify Doctor'),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.orange,
              foregroundColor: Colors.white,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.backgroundLight,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded,
              color: AppColors.textPrimary),
          onPressed: () => Navigator.pop(context),
        ),
        title: const Text(
          'Enter Vitals',
          style: TextStyle(
              color: AppColors.textPrimary,
              fontSize: 20,
              fontWeight: FontWeight.bold),
        ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Enter your current vital readings',
                style: TextStyle(fontSize: 16, color: AppColors.textSecondary),
              ),
              const SizedBox(height: 24),
              _buildVitalInput(
                controller: _heartRateController,
                label: 'Heart Rate (bpm)',
                icon: Icons.favorite,
                hint: 'e.g., 72',
                keyboardType: TextInputType.number,
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: _buildVitalInput(
                      controller: _systolicBPController,
                      label: 'Systolic BP',
                      icon: Icons.monitor_heart,
                      hint: '120',
                      keyboardType: TextInputType.number,
                    ),
                  ),
                  const SizedBox(width: 12),
                  const Padding(
                    padding: EdgeInsets.only(top: 24),
                    child: Text('/',
                        style: TextStyle(
                            fontSize: 24, fontWeight: FontWeight.bold)),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _buildVitalInput(
                      controller: _diastolicBPController,
                      label: 'Diastolic BP',
                      icon: Icons.monitor_heart,
                      hint: '80',
                      keyboardType: TextInputType.number,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              _buildVitalInput(
                controller: _bloodSugarController,
                label: 'Blood Sugar (mg/dL)',
                icon: Icons.water_drop,
                hint: 'e.g., 100',
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
              ),
              const SizedBox(height: 16),
              _buildVitalInput(
                controller: _temperatureController,
                label: 'Temperature (°C)',
                icon: Icons.thermostat,
                hint: 'e.g., 37.0',
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
              ),
              const SizedBox(height: 16),
              _buildVitalInput(
                controller: _spo2Controller,
                label: 'SpO₂ (%)',
                icon: Icons.air,
                hint: 'e.g., 98',
                keyboardType: TextInputType.number,
              ),
              const SizedBox(height: 32),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: _isSaving ? null : _saveVitals,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFE91E63),
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                  child: _isSaving
                      ? const SizedBox(
                          height: 20,
                          width: 20,
                          child: CircularProgressIndicator(
                              color: Colors.white, strokeWidth: 2),
                        )
                      : const Text('Save & Analyze',
                          style: TextStyle(
                              fontSize: 16, fontWeight: FontWeight.bold)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildVitalInput({
    required TextEditingController controller,
    required String label,
    required IconData icon,
    required String hint,
    required TextInputType keyboardType,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label,
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
        TextFormField(
          controller: controller,
          keyboardType: keyboardType,
          decoration: InputDecoration(
            prefixIcon: Icon(icon, color: const Color(0xFFE91E63)),
            hintText: hint,
            filled: true,
            fillColor: Colors.white,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: Colors.grey.shade300),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: Colors.grey.shade300),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: Color(0xFFE91E63), width: 2),
            ),
          ),
        ),
      ],
    );
  }
}
