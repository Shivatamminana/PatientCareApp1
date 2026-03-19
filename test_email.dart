import 'dart:convert';
import 'package:http/http.dart' as http;

void main() async {
  // Test EmailJS API directly
  final serviceId = 'service_7ga3rdd';
  final templateId = 'template_s4my10t';
  final publicKey = '54L7U6pzqsNOgh69v';
  
  print('Testing EmailJS Configuration...');
  print('Service ID: $serviceId');
  print('Template ID: $templateId');
  print('Public Key: $publicKey');
  
  try {
    final response = await http.post(
      Uri.parse('https://api.emailjs.com/api/v1.0/email/send'),
      headers: {
        'Content-Type': 'application/json',
      },
      body: json.encode({
        'service_id': serviceId,
        'template_id': templateId,
        'user_id': publicKey,
        'template_params': {
          'to_email': 'test@example.com',
          'patient_name': 'Test Patient',
          'patient_id': 'P001',
          'room_no': '101',
          'bed_no': 'A',
          'heart_rate': '120',
          'blood_pressure': '140/90',
          'blood_sugar': '180',
          'temperature': '101.5',
          'spo2': '92',
          'risk_level': 'High',
          'risk_score': '7.5',
          'timestamp': '2026-01-23 14:30:00',
          'abnormal_vitals': 'Heart Rate: 120 bpm (Normal: 60-100) - Warning',
        },
      }),
    );
    
    print('Status Code: ${response.statusCode}');
    print('Response: ${response.body}');
    
    if (response.statusCode == 200) {
      print(' SUCCESS: Email API is working!');
    } else {
      print(' FAILED: ${response.statusCode}');
    }
  } catch (e) {
    print(' ERROR: $e');
  }
}
