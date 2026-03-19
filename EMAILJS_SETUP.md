# EmailJS Email Alert Setup Guide

This guide explains how to set up and troubleshoot the email alert feature for sending doctor notifications.

## 📋 Overview

The AI Nutrition app uses **EmailJS REST API** to send email alerts to doctors when patient vitals indicate a health risk. This implementation:

- ✅ Works reliably on Android, iOS, and Web platforms
- ✅ Uses HTTP REST API instead of unreliable Flutter packages
- ✅ Includes retry logic with exponential backoff
- ✅ Provides detailed error messages for debugging
- ✅ Supports environment variable configuration

## 🚀 Quick Setup

### Step 1: Create EmailJS Account

1. Go to [https://dashboard.emailjs.com/](https://dashboard.emailjs.com/)
2. Sign up for a free account (200 emails/month)
3. Verify your email address

### Step 2: Add Email Service

1. In EmailJS dashboard, go to **Email Services**
2. Click **Add New Service**
3. Choose your email provider (Gmail, Outlook, etc.)
4. Follow the setup wizard:
   - For Gmail: Allow "Less secure app access" or use App Password
   - For Outlook: Use your regular credentials
5. Copy the **Service ID** (e.g., `service_7ga3rdd`)

### Step 3: Create Email Template

1. Go to **Email Templates** in EmailJS dashboard
2. Click **Create New Template**
3. Use this template content:

```
Subject: 🚨 URGENT: Patient Alert - {{patient_name}}

Dear Doctor,

This is an automated alert from the AI Nutrition Health Monitoring System.

PATIENT INFORMATION:
-------------------
Name: {{patient_name}}
Patient ID: {{patient_id}}
Room: {{room_no}}
Bed: {{bed_no}}

VITAL SIGNS (at {{timestamp}}):
-------------------
Heart Rate: {{heart_rate}} bpm
Blood Pressure: {{blood_pressure}} mmHg
Blood Sugar: {{blood_sugar}} mg/dL
Temperature: {{temperature}}°F
SpO2: {{spo2}}%

RISK ASSESSMENT:
-------------------
Risk Level: {{risk_level}}
Risk Score: {{risk_score}}

ABNORMAL READINGS:
-------------------
{{abnormal_vitals}}

RECOMMENDED ACTION:
-------------------
Please review the patient immediately and take appropriate action.

---
This is an automated message. Please do not reply to this email.
AI Nutrition Health Monitoring System
```

4. Save and copy the **Template ID** (e.g., `template_s4my10t`)

### Step 4: Get Public Key

1. Go to **Account** → **General** in EmailJS dashboard
2. Find your **Public Key** (e.g., `54L7U6pzqsNOgh69v`)
3. Copy it

### Step 5: Configure .env File

Open `.env` file in your project root and add:

```env
EMAILJS_SERVICE_ID=your_service_id_here
EMAILJS_TEMPLATE_ID=your_template_id_here
EMAILJS_PUBLIC_KEY=your_public_key_here
```

Replace the values with your actual IDs from steps above.

### Step 6: Test

1. Run the app: `flutter run`
2. Enter patient profile with doctor's email
3. Enter abnormal vital signs
4. Click "Notify Doctor" when prompted
5. Check doctor's email inbox

## 🔧 Troubleshooting

### Issue: "Email configuration error"

**Causes:**
- Missing or empty SERVICE_ID, TEMPLATE_ID, or PUBLIC_KEY
- Incorrect IDs (copied template name instead of ID)

**Solutions:**
1. Check `.env` file has all three EmailJS variables
2. Verify IDs are correct in EmailJS dashboard
3. Restart the app after updating `.env`

### Issue: "Invalid email address"

**Causes:**
- Doctor email not set in patient profile
- Invalid email format

**Solutions:**
1. Go to Profile page in app
2. Set valid doctor email address
3. Format: `doctor@example.com`

### Issue: "Email service limit reached"

**Causes:**
- Exceeded EmailJS free tier (200 emails/month)

**Solutions:**
1. Check usage in EmailJS dashboard
2. Upgrade to paid plan if needed
3. Wait for monthly reset

### Issue: "Request timeout"

**Causes:**
- No internet connection
- Firewall blocking requests
- EmailJS servers down

**Solutions:**
1. Check internet connection
2. Test on real device instead of emulator
3. Check EmailJS status page
4. Try again after some time

### Issue: "Network error"

**Causes:**
- No internet permission (Android)
- Network restrictions
- Proxy/VPN blocking

**Solutions:**
1. Verify AndroidManifest.xml has:
   ```xml
   <uses-permission android:name="android.permission.INTERNET" />
   <uses-permission android:name="android.permission.ACCESS_NETWORK_STATE" />
   ```
2. Disable VPN temporarily
3. Test on different network

### Issue: Email sent but not received

**Causes:**
- Email in spam folder
- Sender email not verified in EmailJS
- Template variable mismatch

**Solutions:**
1. Check spam/junk folder
2. Add sender to contacts
3. Verify sender email in EmailJS dashboard
4. Check template variables match code

## 🔍 Debugging

### Enable Debug Logging

The app prints detailed logs. Check console output for:

```
✅ EmailJS initialized successfully
   Service ID: service_7g...
   Template ID: template_s...
   Public Key: 54L7U6pz...

📧 Preparing to send email to: doctor@example.com
📤 Sending email via EmailJS REST API...
   Attempt 1 of 3...
📥 Response Status: 200
📥 Response Body: OK
✅ Email sent successfully on attempt 1!
```

### Common Error Messages

| Error | Meaning | Solution |
|-------|---------|----------|
| `❌ EmailJS validation failed` | Configuration missing | Check .env file |
| `❌ Doctor email is empty` | No email in profile | Set doctor email |
| `❌ Invalid email format` | Wrong email format | Fix email format |
| `❌ Request timeout` | Network issue | Check internet |
| `⚠️ Attempt X failed` | Temporary error | App will retry |

## 📱 Platform-Specific Notes

### Android
- ✅ Works with HTTP REST API
- ✅ Internet permissions already configured
- ✅ Test on real device for best results

### iOS
- ✅ Works with HTTP REST API
- ✅ No additional configuration needed
- ✅ Works on simulator and device

### Web
- ✅ Works with HTTP REST API
- ✅ No CORS issues (Origin header handled)
- ✅ Test on localhost and deployed

## 🎯 Best Practices

1. **Template Variables**: Ensure all variables in EmailJS template match the code
2. **Email Verification**: Verify your sender email in EmailJS dashboard
3. **Quota Monitoring**: Monitor monthly usage in EmailJS dashboard
4. **Error Handling**: App provides retry button for failed sends
5. **Testing**: Test with your own email first before production use

## 📊 Template Variable Reference

These variables are sent from the app to EmailJS:

| Variable | Description | Example |
|----------|-------------|---------|
| `to_email` | Doctor's email | doctor@hospital.com |
| `patient_name` | Patient name | John Doe |
| `patient_id` | Patient ID | P12345 |
| `room_no` | Room number | 101 |
| `bed_no` | Bed number | A |
| `heart_rate` | Heart rate (bpm) | 120 |
| `blood_pressure` | BP reading | 140/90 |
| `blood_sugar` | Blood sugar (mg/dL) | 180 |
| `temperature` | Temperature (°F) | 101.5 |
| `spo2` | Oxygen saturation (%) | 92 |
| `risk_level` | Risk severity | High Risk |
| `risk_score` | Calculated score | 7.5 |
| `timestamp` | Alert time | 2026-01-23 14:30:00 |
| `abnormal_vitals` | List of abnormal readings | Heart Rate: 120... |

## 🆘 Support

If you continue to have issues:

1. Check EmailJS dashboard for error logs
2. Review app console logs for detailed errors
3. Test with a different email service
4. Verify all credentials are correct
5. Check EmailJS community forums

## 🔄 Migration from Flutter Package

The app previously used `emailjs` Flutter package, which was unreliable on mobile. The new implementation:

- Uses EmailJS REST API directly via HTTP
- Works consistently across all platforms
- Includes proper retry logic
- Provides better error messages
- No additional dependencies required

---

**Last Updated:** January 23, 2026  
**Version:** 2.0 (REST API Implementation)
