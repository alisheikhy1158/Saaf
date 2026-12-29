// Covers: course requirement "performance testing". Times the work the phone
// does itself (Saaf AI's answers are network-bound and timed on the server) and
// fails when it is far slower than it should be. The limits are generous
// (a PC is faster than a phone); the measured times are written to
// build/test-results/performance.md for the testing report.
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:saaf/app.dart';
import 'package:saaf/data/demo/demo_content.dart';
import 'package:saaf/data/local/app_database.dart';
import 'package:saaf/data/repositories/fake_auth_repository.dart';
import 'package:saaf/data/repositories/real_product_catalog.dart';
import 'package:saaf/data/services/ai_routine_plan_json.dart';
import 'package:saaf/data/services/image_photo_shrinker.dart';
import 'package:saaf/data/services/web/fake_notification_permission_service.dart';
import 'package:saaf/data/services/web/in_memory_photo_store.dart';
import 'package:saaf/domain/entities/consent_record.dart';
import 'package:saaf/domain/entities/notification_permission.dart';
import 'package:saaf/domain/services/clock.dart';
import 'package:saaf/domain/usecases/build_routine.dart';
import 'package:saaf/presentation/features/home/controllers/home_controller.dart';
import 'package:saaf/presentation/providers/app_router_provider.dart';
import 'package:saaf/presentation/providers/auth_providers.dart';
import 'package:saaf/presentation/providers/consent_providers.dart';
import 'package:saaf/presentation/providers/database_providers.dart';
import 'package:saaf/presentation/providers/demo_data_providers.dart';
import 'package:saaf/presentation/providers/notification_providers.dart';
import 'package:saaf/presentation/providers/scan_providers.dart';

class _Clock implements Clock {
  @override
  DateTime now() => DateTime(2026, 12, 29, 10);
}

final _results = <(String, double, double)>[];

/// Records [name] (measured ms against the limit) and checks the limit.
void _record(String name, double ms, double limitMs) {
  _results.add((name, ms, limitMs));
  expect(
    ms,
    lessThan(limitMs),
    reason: '$name took ${ms.toStringAsFixed(2)} ms',
  );
}

double _ms(Stopwatch w) => w.elapsedMicroseconds / 1000;

void main() {
  tearDownAll(() {
    final out = File('build/test-results/performance.md')
      ..createSync(recursive: true);
    out.writeAsStringSync(
      [
        '| What | Measured (ms) | Limit (ms) |',
        '|---|---:|---:|',
        for (final (name, ms, limit) in _results)
          '| $name | ${ms.toStringAsFixed(2)} | ${limit.toStringAsFixed(0)} |',
      ].join('\n'),
    );
  });

  test('building a routine from the whole catalogue (average of 1,000)', () {
    final build = const BuildRoutine(RealProductCatalog.products);
    build(DemoContent.profile); // warm up
    final w = Stopwatch()..start();
    for (var i = 0; i < 1000; i++) {
      build(DemoContent.profile);
    }
    _record('Build a routine (all 22 catalogue products)', _ms(w) / 1000, 5);
  });

  test('reading a saved Saaf AI plan (average of 1,000)', () {
    final json = AiRoutinePlanJson.encode(DemoContent.plan);
    final w = Stopwatch()..start();
    for (var i = 0; i < 1000; i++) {
      AiRoutinePlanJson.decode(json);
    }
    _record('Read a saved AI plan', _ms(w) / 1000, 5);
  });

  test('shrinking a 12-megapixel photo before it is sent', () async {
    final photo = img.Image(width: 3000, height: 4000);
    for (final p in photo) {
      p
        ..r = (p.x * 255) ~/ 3000
        ..g = (p.y * 255) ~/ 4000
        ..b = 128;
    }
    final jpeg = Uint8List.fromList(img.encodeJpg(photo, quality: 90));
    final w = Stopwatch()..start();
    final small = await const ImagePhotoShrinker().shrink(jpeg);
    _record('Shrink a 12 MP photo to 1024 px', _ms(w), 15000);
    expect(small, isNotNull);
    expect(small!.length, lessThan(jpeg.length));
  });

  group('the local database', () {
    late AppDatabase db;
    late ProviderContainer c;

    setUp(() {
      db = AppDatabase(NativeDatabase.memory());
      c = ProviderContainer(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          authRepositoryProvider.overrideWithValue(FakeAuthRepository()),
          photoStoreProvider.overrideWithValue(InMemoryPhotoStore()),
          clockProvider.overrideWithValue(_Clock()),
        ],
      );
    });
    tearDown(() async {
      c.dispose();
      await db.close();
    });

    test(
      'loading a month of data (scans, photos, ~140 ticks, check-ins)',
      () async {
        final w = Stopwatch()..start();
        await c.read(demoDataControllerProvider.notifier).load();
        _record('Load the demo month into the database', _ms(w), 5000);
        expect(await db.select(db.routineLogRows).get(), isNotEmpty);
      },
    );

    test('Home reading this week\'s ticks', () async {
      await c.read(demoDataControllerProvider.notifier).load();
      c.listen(homeControllerProvider, (_, _) {});
      await Future<void>.delayed(const Duration(milliseconds: 100));
      c.invalidate(homeControllerProvider);
      final w = Stopwatch()..start();
      await c.read(homeControllerProvider.future);
      _record('Home: load the routine and the week', _ms(w), 1000);
    });
  });

  testWidgets('opening Home with a month of data (first frames)', (
    tester,
  ) async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          authRepositoryProvider.overrideWithValue(FakeAuthRepository()),
          photoStoreProvider.overrideWithValue(InMemoryPhotoStore()),
          clockProvider.overrideWithValue(_Clock()),
          notificationPermissionServiceProvider.overrideWithValue(
            FakeNotificationPermissionService(NotificationPermission.denied),
          ),
          reminderSchedulerProvider.overrideWithValue(FakeReminderScheduler()),
        ],
        child: const SaafApp(),
      ),
    );
    final c = ProviderScope.containerOf(tester.element(find.byType(SaafApp)));
    await tester.runAsync(() async {
      final auth = c.read(authRepositoryProvider);
      await auth.signInWithGoogle();
      c
          .read(authSessionControllerProvider.notifier)
          .set(await auth.currentSession());
      await c
          .read(consentRepositoryProvider)
          .save(ConsentRecord(acceptedAt: DateTime(2026), policyVersion: '1'));
      await c.read(demoDataControllerProvider.notifier).load();
    });

    final w = Stopwatch()..start();
    c.read(appRouterProvider).go('/home');
    var frames = 0;
    while (find.textContaining('Himalaya').evaluate().isEmpty && frames < 40) {
      await tester.pump(const Duration(milliseconds: 16));
      frames++;
    }
    w.stop();
    expect(find.textContaining('Himalaya'), findsWidgets);
    _record('Home: build until the routine shows (wall time)', _ms(w), 3000);
  });
}
