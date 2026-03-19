import 'dart:convert';
import 'package:http/http.dart' as http;

void main() async {
  print('Testing with browser-like headers...');
  
  try {
    final response = await http.post(
      Uri.parse('https://api.emailjs.com/api/v1.0/email/send'),
      headers: {
        'Content-Type': 'application/json',
        'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36',
        'Accept': 'application/json',
        'Origin': 'http://localhost',
      },
      body: json.encode({
        'service_id': 'service_7ga3rdd',
        'template_id': 'template_s4my10t',
        'user_id': '54L7U6pzqsNOgh69v',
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
        },
      }),
    );
    
    print('Status: ${response.statusCode}');
    print('Body: ${response.body}');
  } catch (e) {
    print('Error: $e');
  }
}
