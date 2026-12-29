// Covers: course requirement "security testing"; CLAUDE.md rule 8 (no secrets
// in the repository) and store-compliance (no test back doors in a store
// build). Together with test/architecture/native_security_test.dart (HTTPS
// only, no backups of face photos, iOS ATS), the privacy checks in
// test/integration/ai_pipeline_integration_test.dart and the server's own
// tests (backend/ai-proxy/test: sign-in checks, rate limits, input limits).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:saaf/core/config/env.dart';
import 'package:saaf/domain/entities/phone_number.dart';

/// The `flutter build` command of the Codemagic workflow [id].
String _buildCommand(String yaml, String id) {
  final start = yaml.indexOf(RegExp('^  $id:', multiLine: true));
  expect(start, isNonNegative, reason: 'workflow $id exists');
  final next = yaml.indexOf(
    RegExp(r'^  [a-z0-9-]+:', multiLine: true),
    start + 1,
  );
  return yaml.substring(start, next < 0 ? yaml.length : next);
}

/// Files tracked by git (the repository root is one level up).
List<String> _trackedFiles() {
  final result = Process.runSync('git', ['ls-files'], workingDirectory: '..');
  expect(result.exitCode, 0, reason: 'git ls-files works');
  return (result.stdout as String)
      .split('\n')
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty)
      .toList();
}

void main() {
  final yaml = File('../codemagic.yaml').readAsStringSync();
  const testOnlyFlags = [
    'DEMO_DATA',
    'PHONE_TEST_MODE',
    'DIAGNOSTICS',
    'FAKE_PURCHASES',
    'FAKE_CAMERA',
  ];

  group('store builds have no test back doors', () {
    for (final workflow in ['android-release', 'ios-release']) {
      test('$workflow sets none of the test-only flags', () {
        final build = _buildCommand(yaml, workflow);
        for (final flag in testOnlyFlags) {
          expect(build, isNot(contains('$flag=true')), reason: flag);
        }
      });
    }

    test('the test app is a separate workflow and may use them', () {
      final build = _buildCommand(yaml, 'android-test-build');
      expect(build, contains('DEMO_DATA=true'));
    });

    test('this build (tests, like a store build) has every flag off', () {
      expect(Env.demoData, isFalse);
      expect(Env.phoneTestMode, isFalse);
      expect(Env.diagnostics, isFalse);
      expect(Env.fakePurchases, isFalse);
      expect(Env.fakeCamera, isFalse);
    });
  });

  group('no secrets in the repository', () {
    test('no signing keys, store keys or service-account files', () {
      final bad = RegExp(
        r'(\.jks|\.keystore|\.p8|\.p12|\.pem|\.env|service[-_]?account.*\.json'
        r'|google-services\.json|GoogleService-Info\.plist)$',
        caseSensitive: false,
      );
      expect(_trackedFiles().where(bad.hasMatch), isEmpty);
    });

    test('no API keys or private keys written in the code', () {
      final patterns = {
        'private key': RegExp(r'-----BEGIN [A-Z ]*PRIVATE KEY-----'),
        'Google API key': RegExp(r'AIza[0-9A-Za-z_\-]{35}'),
        'Groq key': RegExp(r'gsk_[0-9A-Za-z]{20,}'),
        'RevenueCat key': RegExp(r'\b(goog|appl)_[0-9A-Za-z]{20,}'),
        'Stripe live key': RegExp(r'sk_live_[0-9A-Za-z]{10,}'),
        'Cloudflare token': RegExp(r'CLOUDFLARE_API_TOKEN\s*[=:]\s*\S{20,}'),
      };
      final text = RegExp(
        r'\.(dart|js|mjs|ts|json|ya?ml|toml|xml|plist|gradle|kts|properties|html|md)$',
      );
      final found = <String>[];
      for (final path in _trackedFiles().where(text.hasMatch)) {
        final file = File('../$path');
        if (!file.existsSync()) continue;
        final content = file.readAsStringSync();
        for (final MapEntry(:key, :value) in patterns.entries) {
          if (value.hasMatch(content)) found.add('$path: $key');
        }
      }
      expect(found, isEmpty);
    });

    test('the AI server key stays on the server (never in the app)', () {
      final app = Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'));
      for (final file in app) {
        expect(
          file.readAsStringSync(),
          isNot(contains('api.groq.com')),
          reason: file.path,
        );
      }
    });
  });

  group('input checks', () {
    test('only Pakistani mobile numbers are accepted', () {
      for (final bad in [
        '',
        '123',
        '31245678901234',
        "3124567890'; DROP TABLE users;--",
        '<script>alert(1)</script>',
        '+1 202 555 0100',
      ]) {
        expect(PhoneNumber.parse(bad).isOk, isFalse, reason: bad);
      }
      expect(PhoneNumber.parse('312 456 7890').isOk, isTrue);
    });
  });
}
