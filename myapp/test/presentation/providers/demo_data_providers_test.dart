// Covers: course requirement "proper test data and database population" — the
// test app's "Load demo data" fills every screen from the local database in
// one tap (without asking Saaf AI), and "Clear demo data" empties it again
// while keeping the sign-in and the privacy consent.
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:saaf/data/local/app_database.dart';
import 'package:saaf/data/repositories/fake_auth_repository.dart';
import 'package:saaf/data/services/web/in_memory_photo_store.dart';
import 'package:saaf/domain/entities/ai_context.dart';
import 'package:saaf/domain/entities/consent_record.dart';
import 'package:saaf/domain/entities/product.dart';
import 'package:saaf/domain/entities/skin_profile.dart';
import 'package:saaf/domain/repositories/routine_log_repository.dart';
import 'package:saaf/domain/services/ai_product_service.dart';
import 'package:saaf/domain/services/clock.dart';
import 'package:saaf/presentation/features/home/controllers/home_controller.dart';
import 'package:saaf/presentation/providers/ai_providers.dart';
import 'package:saaf/presentation/providers/ai_routine_providers.dart';
import 'package:saaf/presentation/providers/analysis_providers.dart';
import 'package:saaf/presentation/providers/auth_providers.dart';
import 'package:saaf/presentation/providers/check_in_providers.dart';
import 'package:saaf/presentation/providers/completed_scan.dart';
import 'package:saaf/presentation/providers/consent_providers.dart';
import 'package:saaf/presentation/providers/database_providers.dart';
import 'package:saaf/presentation/providers/demo_data_providers.dart';
import 'package:saaf/presentation/providers/onboarding_status.dart';
import 'package:saaf/presentation/providers/home_providers.dart';
import 'package:saaf/presentation/providers/progress_providers.dart';
import 'package:saaf/presentation/providers/routine_providers.dart';
import 'package:saaf/presentation/providers/scan_providers.dart';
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

  ProviderContainer start() {
    final c = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        authRepositoryProvider.overrideWithValue(FakeAuthRepository()),
        photoStoreProvider.overrideWithValue(InMemoryPhotoStore()),
        clockProvider.overrideWithValue(_Clock()),
        aiProductServiceProvider.overrideWithValue(products),
      ],
    );
    addTearDown(c.dispose);
    // Keep the screens' providers alive, as the open screens would.
    c
      ..listen(scanHistoryProvider, (_, _) {})
      ..listen(completedScanProvider, (_, _) {})
      ..listen(aiConsentStateProvider, (_, _) {})
      ..listen(skinProfileControllerProvider, (_, _) {})
      ..listen(consentStatusProvider, (_, _) {});
    return c;
  }

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 100));

  test('is only offered when the build says so (never in a store build)', () {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    expect(c.read(demoDataAvailableProvider), isFalse);
  });

  test('one tap fills every screen, without asking Saaf AI', () async {
    final c = start();
    await c.read(demoDataControllerProvider.notifier).load();
    await settle();

    // Two face scans two weeks apart, both analysed, the latest one current.
    final history = c.read(scanHistoryProvider);
    expect(history, hasLength(2));
    expect(c.read(completedScanProvider)?.id, history.last.id);
    expect(history.last.takenAt.difference(history.first.takenAt).inDays, 14);
    for (final scan in history) {
      final front = frontPhotoOf(scan)!;
      expect((await c.read(photoStoreProvider).load(front)).isOk, isTrue);
    }
    final analysis = await c.read(skinAnalysisProvider.future);
    expect(analysis?.metrics, hasLength(4));
    final progress = await c.read(progressViewProvider.future);
    expect(progress?.progress, isNotNull);

    // Quiz answers, Saaf AI on, current products.
    expect(c.read(skinProfileControllerProvider).skinType, isNotNull);
    expect(c.read(aiConsentStateProvider), isTrue);
    expect(await c.read(currentProductsProvider.future), hasLength(3));

    // The routine comes from the saved plan: no web research was asked for.
    c.listen(aiRoutinePlanControllerProvider, (_, _) {});
    final plan = await c.read(aiRoutinePlanControllerProvider.future);
    expect(plan, isNotNull);
    expect(plan!.current, hasLength(3));
    verifyNever(
      () => products.planRoutine(
        context: any(named: 'context'),
        currentProducts: any(named: 'currentProducts'),
        scan: any(named: 'scan'),
      ),
    );
    final routine = await c.read(routineProvider.future);
    expect(routine.morning, isNotEmpty);
    expect(routine.night, isNotEmpty);

    // A month of ticked steps, matching the routine's own steps.
    final keys = {
      for (final s in routine.morning)
        routineStepKey(RoutineTime.morning, s.product),
      for (final s in routine.night)
        routineStepKey(RoutineTime.night, s.product),
    };
    final log = c.read(routineLogRepositoryProvider);
    var daysWithTicks = 0;
    for (var i = 1; i <= 30; i++) {
      final done = await log.doneKeys(DateTime(2026, 12, 29 - i));
      if (done.isNotEmpty) daysWithTicks++;
      expect(keys.containsAll(done), isTrue);
    }
    expect(daysWithTicks, greaterThanOrEqualTo(20));
    c.listen(homeControllerProvider, (_, _) {});
    final home = await c.read(homeControllerProvider.future);
    expect(home.doneByDay.values.any((d) => d.isNotEmpty), isTrue);

    // Weekly check-ins.
    expect(await c.read(checkInRepositoryProvider).all(), hasLength(4));
  });

  test('the demo data is still there after a restart', () async {
    final first = start();
    await first.read(demoDataControllerProvider.notifier).load();
    await settle();

    final second = start();
    await settle();
    expect(second.read(scanHistoryProvider), hasLength(2));
    second.listen(aiRoutinePlanControllerProvider, (_, _) {});
    expect(
      await second.read(aiRoutinePlanControllerProvider.future),
      isNotNull,
    );
    verifyNever(
      () => products.planRoutine(
        context: any(named: 'context'),
        currentProducts: any(named: 'currentProducts'),
        scan: any(named: 'scan'),
      ),
    );
  });

  test(
    'clearing empties it all but keeps the sign-in and the consent',
    () async {
      final c = start();
      await c
          .read(consentRepositoryProvider)
          .save(ConsentRecord(acceptedAt: DateTime(2026), policyVersion: 'v'));
      final session = await c.read(authRepositoryProvider).currentSession();
      await c.read(demoDataControllerProvider.notifier).load();
      await settle();

      await c.read(demoDataControllerProvider.notifier).clear();
      await settle();

      expect(c.read(scanHistoryProvider), isEmpty);
      expect(c.read(completedScanProvider), isNull);
      expect(c.read(skinProfileControllerProvider), const SkinProfile());
      expect(await c.read(currentProductsProvider.future), isEmpty);
      expect(await c.read(checkInRepositoryProvider).all(), isEmpty);
      c.listen(aiRoutinePlanControllerProvider, (_, _) {});
      expect(await c.read(aiRoutinePlanControllerProvider.future), isNull);
      expect(c.read(consentStatusProvider), isTrue);
      expect(await c.read(authRepositoryProvider).currentSession(), session);
    },
  );
}
