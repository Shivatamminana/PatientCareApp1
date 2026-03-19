#!/usr/bin/env python3
import re

# Read the file
with open(r'c:\FlutterProjects\ai_nutrition\lib\main.dart', 'r', encoding='utf-8') as f:
    content = f.read()

# Pattern to match the Row-based SnackBar for success
old_success = r'''content: Row\(
                        children: \[
                          Icon\(Icons\.check_circle, color: Colors\.white\),
                          SizedBox\(width: 8\),
                          Expanded\(
                            child: Text\(
                              '✅ AI Agent alert sent to \$\{patientProfile\.doctorEmail\}',
                            \),
                          \),
                        \],
                      \),'''

new_success = '''content: Text('✅ AI Agent alert sent to ${patientProfile.doctorEmail}'),'''

# Replace
content = re.sub(old_success, new_success, content, flags=re.MULTILINE)

# Write back
with open(r'c:\FlutterProjects\ai_nutrition\lib\main.dart', 'w', encoding='utf-8') as f:
    f.write(content)

print("Fixed!")
