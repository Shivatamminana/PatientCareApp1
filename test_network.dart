import 'dart:convert';
import 'package:http/http.dart' as http;

// Quick network test to diagnose email sending issues
void main() async {
  print('🔍 NETWORK DIAGNOSTICS TEST');
  print('=' * 60);

  // Test 1: Can we reach Google?
  print('\n📡 Test 1: Basic internet connectivity (Google)');
  try {
    final response = await http
        .get(Uri.parse('https://www.google.com'))
        .timeout(Duration(seconds: 10));
    print('✅ SUCCESS - Status: ${response.statusCode}');
  } catch (e) {
    print('❌ FAILED - Error: $e');
    print('   Error type: ${e.runtimeType}');
  }

  // Test 2: Can we reach EmailJS API?
  print('\n📡 Test 2: EmailJS API accessibility');
  try {
    final response = await http
        .get(Uri.parse('https://api.emailjs.com'))
        .timeout(Duration(seconds: 10));
    print('✅ SUCCESS - Status: ${response.statusCode}');
  } catch (e) {
    print('❌ FAILED - Error: $e');
    print('   Error type: ${e.runtimeType}');
  }

  // Test 3: Can we send actual email?
  print(
      '\n📡 Test 3: Sending test email via EmailJS (without Accept-Encoding)');
  try {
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
            'service_id': 'service_feqa5v6',
            'template_id': 'template_s4my10t',
            'user_id': '54L7U6pzqsNOgh69v',
            'template_params': {
              'to_email': 'test@example.com',
              'email': 'test@example.com',
              'patient_name': 'Test Patient',
              'patient_id': 'TEST123',
              'room_no': '101',
              'bed_no': 'A1',
              'risk_level': 'High',
              'timestamp': DateTime.now().toString(),
              'abnormal_vitals': 'Heart Rate: 120 - Critical',
            },
          }),
        )
        .timeout(Duration(seconds: 30));

    print('✅ SUCCESS - Status: ${response.statusCode}');
    print('   Response: ${response.body}');
  } catch (e) {
    print('❌ FAILED - Error: $e');
    print('   Error type: ${e.runtimeType}');
  }

  print('\n' + '=' * 60);
  print('✅ DIAGNOSTICS COMPLETE');
}
