import 'dart:convert';
import 'package:http/http.dart' as http;

// EmailJS Configuration Validator and Tester
void main() async {
  print('╔═══════════════════════════════════════════════════════════════╗');
  print('║          EmailJS Configuration Diagnostic Tool                ║');
  print('╚═══════════════════════════════════════════════════════════════╝\n');

  // Read from .env or use defaults
  const serviceId = 'service_feqa5v6';
  const templateId = 'template_s4my10t';
  const publicKey = '54L7U6pzqsNOgh69v';

  print('📋 Current Configuration:');
  print('   Service ID  : $serviceId');
  print('   Template ID : $templateId');
  print('   Public Key  : $publicKey\n');

  // Test 1: Check API Accessibility
  print('🔍 Test 1: Checking EmailJS API Accessibility...');
  try {
    final pingResponse = await http
        .get(Uri.parse('https://api.emailjs.com'))
        .timeout(Duration(seconds: 10));
    print('   ✅ API is reachable (Status: ${pingResponse.statusCode})');
  } catch (e) {
    print('   ❌ Cannot reach EmailJS API: $e');
    print('   → Check your internet connection\n');
    return;
  }

  // Test 2: Validate Configuration
  print('\n🔍 Test 2: Validating Configuration...');

  if (serviceId.isEmpty || !serviceId.startsWith('service_')) {
    print('   ❌ Invalid SERVICE_ID format');
    print('   → Should start with "service_"\n');
    return;
  }
  print('   ✅ SERVICE_ID format is valid');

  if (templateId.isEmpty || !templateId.startsWith('template_')) {
    print('   ❌ Invalid TEMPLATE_ID format');
    print('   → Should start with "template_"\n');
    return;
  }
  print('   ✅ TEMPLATE_ID format is valid');

  if (publicKey.isEmpty || publicKey.length < 10) {
    print('   ❌ Invalid PUBLIC_KEY');
    print('   → Should be at least 10 characters\n');
    return;
  }
  print('   ✅ PUBLIC_KEY format is valid');

  // Test 3: Send Test Email
  print('\n🔍 Test 3: Sending Test Email...');
  print('   Target: test@example.com (dummy address)');

  try {
    final response = await http
        .post(
          Uri.parse('https://api.emailjs.com/api/v1.0/email/send'),
          headers: {
            'Content-Type': 'application/json',
            'User-Agent':
                'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36',
            'Accept': 'application/json',
            'Origin': 'http://localhost',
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
              'abnormal_vitals': 'Test data',
            },
          }),
        )
        .timeout(Duration(seconds: 30));

    print('   📥 HTTP Status: ${response.statusCode}');
    print('   📥 Response: ${response.body}\n');

    if (response.statusCode == 200) {
      print(
          '╔═══════════════════════════════════════════════════════════════╗');
      print('║  ✅ SUCCESS! Email configuration is working correctly!        ║');
      print(
          '╚═══════════════════════════════════════════════════════════════╝');
    } else {
      print(
          '╔═══════════════════════════════════════════════════════════════╗');
      print('║  ❌ CONFIGURATION ERROR DETECTED                              ║');
      print(
          '╚═══════════════════════════════════════════════════════════════╝\n');

      if (response.statusCode == 400) {
        final body = response.body.toLowerCase();

        if (body.contains('service') && body.contains('not found')) {
          print('🔴 ERROR: Service ID not found\n');
          print('📝 HOW TO FIX:');
          print('   1. Go to: https://dashboard.emailjs.com/admin');
          print('   2. Click "Add New Service" or select existing service');
          print('   3. Copy the SERVICE_ID (e.g., service_abc1234)');
          print('   4. Update .env file with correct SERVICE_ID');
          print('   5. Restart the app\n');
        } else if (body.contains('template') && body.contains('not found')) {
          print('🔴 ERROR: Template ID not found\n');
          print('📝 HOW TO FIX:');
          print('   1. Go to: https://dashboard.emailjs.com/admin/templates');
          print('   2. Click "Create New Template"');
          print(
              '   3. Add template variables (patient_name, heart_rate, etc.)');
          print('   4. Save and copy TEMPLATE_ID (NOT the template name!)');
          print('   5. Update .env file with correct TEMPLATE_ID');
          print('   6. Restart the app\n');
        } else if (body.contains('public') || body.contains('user_id')) {
          print('🔴 ERROR: Invalid Public Key\n');
          print('📝 HOW TO FIX:');
          print('   1. Go to: https://dashboard.emailjs.com/admin/account');
          print('   2. Copy your Public Key');
          print('   3. Update .env file with correct PUBLIC_KEY');
          print('   4. Restart the app\n');
        } else {
          print('🔴 ERROR: ${response.body}\n');
          print('📝 GENERAL TROUBLESHOOTING:');
          print('   1. Verify all IDs in EmailJS dashboard');
          print('   2. Check template variable names match');
          print('   3. Ensure sender email is verified');
          print('   4. Check you haven\'t exceeded free tier (200/month)\n');
        }
      } else if (response.statusCode == 403) {
        print('🔴 ERROR: Access Denied (403 Forbidden)\n');
        print('📝 HOW TO FIX:');
        print('   1. Verify your EmailJS account email');
        print('   2. Check if API access is enabled in your account');
        print('   3. Ensure you\'re not on a restricted network/VPN');
        print('   4. Try creating a new service in EmailJS dashboard\n');
      } else if (response.statusCode == 429) {
        print('🔴 ERROR: Rate Limit Exceeded\n');
        print('📝 HOW TO FIX:');
        print('   1. You\'ve sent too many emails (200/month limit)');
        print('   2. Wait until next month or upgrade to paid plan');
        print('   3. Check: https://dashboard.emailjs.com/admin/account\n');
      }
    }
  } catch (e) {
    print('   ❌ Network Error: $e\n');
    print('📝 HOW TO FIX:');
    print('   1. Check your internet connection');
    print('   2. Disable VPN if active');
    print('   3. Try again in a few minutes\n');
  }

  print('\n📚 RESOURCES:');
  print('   • EmailJS Dashboard: https://dashboard.emailjs.com');
  print('   • Documentation: https://www.emailjs.com/docs/');
  print('   • Template Setup: https://www.emailjs.com/docs/examples/');
}
