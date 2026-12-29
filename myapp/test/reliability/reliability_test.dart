// Covers: course requirement "responsiveness and reliability testing". The app
// keeps working when what it depends on goes wrong: Saaf AI down or slow, the
// network gone, damaged saved data, repeated restarts; and every main screen
// fits every screen size, 200 % text and Urdu (right to left) with a full
// month of data. (Each screen's own tests check its layout matrix too.)
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:saaf/app.dart';
import 'package:saaf/core/error/failure.dart';
import 'package:saaf/core/error/result.dart';
import 'package:saaf/data/demo/demo_content.dart';
import 'package:saaf/data/local/app_database.dart';
import 'package:saaf/data/repositories/fake_auth_repository.dart';
import 'package:saaf/data/services/web/fake_notification_permission_service.dart';
import 'package:saaf/data/services/web/in_memory_photo_store.dart';
import 'package:saaf/domain/entities/ai_context.dart';
import 'package:saaf/domain/entities/ai_routine_plan.dart';
import 'package:saaf/domain/entities/consent_record.dart';
import 'package:saaf/domain/entities/notification_permission.dart';
import 'package:saaf/domain/services/ai_product_service.dart';
import 'package:saaf/domain/services/clock.dart';
import 'package:saaf/presentation/providers/ai_providers.dart';
import 'package:saaf/presentation/providers/ai_routine_providers.dart';
import 'package:saaf/presentation/providers/analysis_providers.dart';
import 'package:saaf/presentation/providers/app_router_provider.dart';
import 'package:saaf/presentation/providers/auth_providers.dart';
import 'package:saaf/presentation/providers/consent_providers.dart';
import 'package:saaf/presentation/providers/database_providers.dart';
import 'package:saaf/presentation/providers/demo_data_providers.dart';
import 'package:saaf/presentation/providers/life_providers.dart';
import 'package:saaf/presentation/providers/notification_providers.dart';
import 'package:saaf/presentation/providers/progress_providers.dart';
import 'package:saaf/presentation/providers/scan_providers.dart';
import 'package:saaf/presentation/providers/settings_providers.dart';
import 'package:saaf/presentation/providers/skin_profile_providers.dart';

class _Clock implements Clock {
  @override
  DateTime now() => DateTime(2026, 12, 29, 10);
}

class _MockProducts extends Mock implements AiProductService {}

class _FakeContext extends Fake implements AiContext {}

void main() {
  setUpAll(() => registerFallbackValue(_FakeContext()));

  late AppDatabase db;
  late _MockProducts products;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    products = _MockProducts();
  });
  tearDown(() => db.close());

  List<Override> fakes() => [
    appDatabaseProvider.overrideWithValue(db),
    authRepositoryProvider.overrideWithValue(FakeAuthRepository()),
    photoStoreProvider.overrideWithValue(InMemoryPhotoStore()),
    clockProvider.overrideWithValue(_Clock()),
    aiProductServiceProvider.overrideWithValue(products),
    notificationPermissionServiceProvider.overrideWithValue(
      FakeNotificationPermissionService(NotificationPermission.denied),
    ),
    reminderSchedulerProvider.overrideWithValue(FakeReminderScheduler()),
  ];

  ProviderContainer start() {
    final c = ProviderContainer(overrides: fakes());
    addTearDown(c.dispose);
    c
      ..listen(scanHistoryProvider, (_, _) {})
      ..listen(skinProfileControllerProvider, (_, _) {})
      ..listen(aiConsentStateProvider, (_, _) {});
    return c;
  }

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 100));

  Future<void> planAnswers(List<Result<AiRoutinePlan>> answers) async {
    final queue = [...answers];
    when(
      () => products.planRoutine(
        context: any(named: 'context'),
        currentProducts: any(named: 'currentProducts'),
        scan: any(named: 'scan'),
      ),
    ).thenAnswer((_) async => queue.removeAt(0));
  }

  /// A month of use whose saved plan is then forgotten, so the next build
  /// has to ask Saaf AI again.
  Future<ProviderContainer> monthWithoutPlan() async {
    final c = start();
    await c.read(demoDataControllerProvider.notifier).load();
    await c
        .read(settingsRepositoryProvider)
        .write(SettingNames.aiRoutinePlan, null);
    c.invalidate(aiRoutinePlanControllerProvider);
    await settle();
    return c;
  }

  group('Saaf AI or the network fails', () {
    for (final (name, failure) in [
      ('the AI server is down', const ServiceUnavailable()),
      ('no connection', const NetworkFailure()),
      ('the daily limit is reached', const RateLimited()),
      ('a reply it cannot read', const UnknownFailure('ai-routine')),
    ]) {
      test('$name: a clear error, then Retry works', () async {
        await planAnswers([Err(failure), Ok(DemoContent.plan)]);
        final c = await monthWithoutPlan();
        c.listen(aiRoutinePlanControllerProvider, (_, _) {});

        await expectLater(
          c.read(aiRoutinePlanControllerProvider.future),
          throwsA(isA<Failure>()),
        );
        expect(c.read(aiRoutinePlanControllerProvider).hasError, isTrue);
        // The rest of the app still has its data.
        expect(c.read(scanHistoryProvider), hasLength(2));
        expect(await c.read(skinAnalysisProvider.future), isNotNull);

        c.read(aiRoutinePlanControllerProvider.notifier).retry();
        expect(await c.read(aiRoutinePlanControllerProvider.future), isNotNull);
      });
    }

    test('a failure is never retried by itself (no hidden repeat requests '
        'that use up the daily limit)', () async {
      await planAnswers([const Err(ServiceUnavailable())]);
      final c = await monthWithoutPlan();
      c.listen(aiRoutinePlanControllerProvider, (_, _) {});
      await expectLater(
        c.read(aiRoutinePlanControllerProvider.future),
        throwsA(isA<Failure>()),
      );
      await Future<void>.delayed(const Duration(milliseconds: 500));
      verify(
        () => products.planRoutine(
          context: any(named: 'context'),
          currentProducts: any(named: 'currentProducts'),
          scan: any(named: 'scan'),
        ),
      ).called(1);
    });
  });

  group('damaged saved data', () {
    test(
      'garbage in every saved setting is treated as "nothing saved"',
      () async {
        final first = start();
        final settings = first.read(settingsRepositoryProvider);
        for (final name in SettingNames.personal) {
          await settings.write(name, '{not json[');
        }
        await settings.write(SettingNames.reminders, '{not json[');

        final c = start();
        expect(await c.read(aiSkinEstimatesProvider.future), isEmpty);
        expect(await c.read(currentProductsProvider.future), isEmpty);
        expect(await c.read(routineChoicesProvider.future), isEmpty);
        expect(await c.read(introductionControllerProvider.future), isNull);
        expect(await c.read(lifeEventControllerProvider.future), isNull);
      },
    );
  });

  group('restarts', () {
    test('five restarts in a row keep every scan and answer', () async {
      final first = start();
      await first.read(demoDataControllerProvider.notifier).load();
      await settle();
      for (var i = 0; i < 5; i++) {
        final c = start();
        await settle();
        expect(c.read(scanHistoryProvider), hasLength(2), reason: 'run $i');
        expect(c.read(aiConsentStateProvider), isTrue, reason: 'run $i');
        expect(
          await c.read(currentProductsProvider.future),
          hasLength(3),
          reason: 'run $i',
        );
      }
    });
  });

  group('responsive with a full month of data', () {
    const sizes = [
      Size(320, 568),
      Size(360, 640),
      Size(390, 844),
      Size(768, 1024),
      Size(1280, 800),
    ];
    const screens = {
      '/home': 'home',
      '/routine': 'routine',
      '/monthly-progress': 'monthlyProgress',
      '/weekly-check-in': 'weeklyCheckIn',
      '/my-products': 'myProducts',
      '/profile': 'profile',
    };

    Future<void> openMonth(
      WidgetTester tester, {
      required Size size,
      double textScale = 1,
      Locale? locale,
    }) async {
      tester.view
        ..devicePixelRatio = 1
        ..physicalSize = size;
      tester.platformDispatcher.textScaleFactorTestValue = textScale;
      if (locale != null) tester.platformDispatcher.localeTestValue = locale;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearAllTestValues);

      await tester.pumpWidget(
        ProviderScope(overrides: fakes(), child: const SaafApp()),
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
            .save(
              ConsentRecord(acceptedAt: DateTime(2026), policyVersion: '1'),
            );
        await c.read(demoDataControllerProvider.notifier).load();
      });
      if (locale != null) {
        await c
            .read(settingsRepositoryProvider)
            .write(SettingNames.language, locale.languageCode);
      }
    }

    Future<void> visitAll(WidgetTester tester, String config) async {
      final c = ProviderScope.containerOf(tester.element(find.byType(SaafApp)));
      for (final MapEntry(key: path, value: name) in screens.entries) {
        c.read(appRouterProvider).go(path);
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 150));
        }
        expect(tester.takeException(), isNull, reason: '$path at $config');
        expect(
          find.byKey(ValueKey('screen-$name')),
          findsOneWidget,
          reason: '$path is shown at $config',
        );
      }
    }

    for (final size in sizes) {
      testWidgets('every main screen fits ${size.width.toInt()}×'
          '${size.height.toInt()}', (tester) async {
        await openMonth(tester, size: size);
        await visitAll(tester, '$size');
      });
    }

    testWidgets('every main screen fits 200 % text on a small phone', (
      tester,
    ) async {
      await openMonth(tester, size: const Size(360, 640), textScale: 2);
      await visitAll(tester, '200 % text');
    });

    testWidgets('every main screen works in Urdu (right to left)', (
      tester,
    ) async {
      await openMonth(
        tester,
        size: const Size(390, 844),
        locale: const Locale('ur'),
      );
      await visitAll(tester, 'Urdu');
    });
  });
}
