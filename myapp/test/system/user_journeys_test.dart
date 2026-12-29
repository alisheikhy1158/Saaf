// Covers: course requirements "complete, functional user flows" and "system
// testing". The whole app as a user meets it: the real router with its guard
// (sign in → privacy consent → skin quiz), the real screens and a real
// database (drift, in memory). Only what needs a phone or the internet is
// faked: the sign-in backend, the photo files, notifications and Saaf AI.
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:saaf/app.dart';
import 'package:saaf/data/local/app_database.dart';
import 'package:saaf/data/repositories/fake_auth_repository.dart';
import 'package:saaf/data/services/web/fake_notification_permission_service.dart';
import 'package:saaf/data/services/web/in_memory_photo_store.dart';
import 'package:saaf/domain/entities/consent_record.dart';
import 'package:saaf/domain/entities/notification_permission.dart';
import 'package:saaf/domain/services/clock.dart';
import 'package:saaf/presentation/providers/app_router_provider.dart';
import 'package:saaf/presentation/providers/auth_providers.dart';
import 'package:saaf/presentation/providers/consent_providers.dart';
import 'package:saaf/presentation/providers/database_providers.dart';
import 'package:saaf/presentation/providers/demo_data_providers.dart';
import 'package:saaf/presentation/providers/notification_providers.dart';
import 'package:saaf/presentation/providers/progress_providers.dart';
import 'package:saaf/presentation/providers/scan_providers.dart';
import 'package:saaf/presentation/providers/skin_profile_providers.dart';
import 'package:saaf/presentation/widgets/common/saaf_option_tile.dart';

class _Clock implements Clock {
  @override
  DateTime now() => DateTime(2026, 12, 29, 10);
}

/// Fixed-length pumps: a spinner anywhere would hang `pumpAndSettle`.
Future<void> settle(WidgetTester tester, [int frames = 6]) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 150));
  }
}

void main() {
  late AppDatabase db;
  late FakeAuthRepository auth;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    auth = FakeAuthRepository();
  });
  tearDown(() => db.close());

  /// Opens the real app (guarded router) on a tall phone screen.
  Future<void> openApp(
    WidgetTester tester, {
    List<Override> overrides = const [],
  }) async {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = const Size(390, 1600);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          authRepositoryProvider.overrideWithValue(auth),
          photoStoreProvider.overrideWithValue(InMemoryPhotoStore()),
          clockProvider.overrideWithValue(_Clock()),
          notificationPermissionServiceProvider.overrideWithValue(
            FakeNotificationPermissionService(NotificationPermission.denied),
          ),
          reminderSchedulerProvider.overrideWithValue(FakeReminderScheduler()),
          ...overrides,
        ],
        child: const SaafApp(),
      ),
    );
    await settle(tester);
  }

  ProviderContainer container(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(SaafApp)));

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pump();
    await tester.tap(finder, warnIfMissed: false);
    await settle(tester);
  }

  Finder screen(String name) => find.byKey(ValueKey('screen-$name'));

  Future<void> go(WidgetTester tester, String path) async {
    container(tester).read(appRouterProvider).go(path);
    await settle(tester);
  }

  /// Signed in on this phone, consent given and the quiz done (a returning
  /// user), with the test app's demo month loaded.
  Future<void> openWithDemoMonth(WidgetTester tester) async {
    await auth.signInWithGoogle();
    await openApp(tester);
    final c = container(tester);
    c
        .read(authSessionControllerProvider.notifier)
        .set(await auth.currentSession());
    await c
        .read(consentRepositoryProvider)
        .save(
          ConsentRecord(acceptedAt: DateTime(2026, 11), policyVersion: '1'),
        );
    await c.read(demoDataControllerProvider.notifier).load();
    await go(tester, '/home');
  }

  group('a new user', () {
    testWidgets('signs up with a phone number, agrees, answers the quiz and '
        'reaches their products (everything saved in the database)', (
      tester,
    ) async {
      await openApp(tester);
      expect(screen('welcome'), findsOneWidget);

      // Nothing past the welcome screen is open before signing in.
      await go(tester, '/home');
      expect(screen('welcome'), findsOneWidget);

      await tap(tester, find.text('Get started'));
      expect(screen('signUp'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '3124567890');
      await settle(tester);
      await tap(tester, find.widgetWithText(FilledButton, 'Send code'));
      expect(screen('verifyCode'), findsOneWidget);

      for (final digit in FakeAuthRepository.fixedCode.split('')) {
        await tester.tap(find.byKey(ValueKey('saaf-key-$digit')));
        await tester.pump();
      }
      await tap(tester, find.widgetWithText(FilledButton, 'Verify'));

      // The guard: consent comes before anything else.
      expect(screen('privacyConsent'), findsOneWidget);
      await go(tester, '/home');
      expect(screen('privacyConsent'), findsOneWidget);
      for (final box
          in find.byKey(const ValueKey('saaf-check-box')).evaluate().toList()) {
        await tester.tap(find.byWidget(box.widget), warnIfMissed: false);
        await tester.pump();
      }
      await tap(
        tester,
        find.widgetWithText(FilledButton, 'Agree and continue'),
      );
      expect(screen('skinQuiz'), findsOneWidget);
      expect(await db.select(db.consentRows).get(), hasLength(1));

      // Five quiz steps: the first answer each time.
      for (var step = 1; step <= 5; step++) {
        expect(find.text('STEP $step OF 5'), findsOneWidget);
        await tap(tester, find.byType(SaafOptionTile).first);
        await tap(
          tester,
          find.descendant(
            of: find.byKey(const ValueKey('quiz-next')),
            matching: find.byType(FilledButton),
          ),
        );
      }
      expect(screen('myProducts'), findsOneWidget);
      final saved = await db.select(db.skinProfileRows).getSingle();
      expect(saved.skinType, isNotNull);
      expect(saved.budget, isNotNull);

      // Set up: Home is open now.
      await go(tester, '/home');
      expect(screen('home'), findsOneWidget);
    });
  });

  group('a returning user with a month of use (demo data)', () {
    testWidgets('Home shows today\'s routine; the bottom bar reaches Routine, '
        'Progress and Profile with their data', (tester) async {
      await openWithDemoMonth(tester);
      expect(screen('home'), findsOneWidget);
      expect(find.textContaining('Himalaya'), findsWidgets);

      await go(tester, '/routine');
      expect(screen('routine'), findsOneWidget);
      expect(find.textContaining('Daneen'), findsWidgets);

      await go(tester, '/monthly-progress');
      expect(screen('monthlyProgress'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await go(tester, '/profile');
      expect(screen('profile'), findsOneWidget);
      expect(find.text('Ayesha'), findsWidgets);
    });

    testWidgets('unticking a step on Home is saved and survives a restart', (
      tester,
    ) async {
      await openWithDemoMonth(tester);
      final before = await db.select(db.routineLogRows).get();
      // Before 3 pm Home shows the morning routine, already ticked today.
      await tap(tester, find.textContaining('Himalaya').first);
      final after = await db.select(db.routineLogRows).get();
      expect(after, hasLength(before.length - 1));

      // A restart reads the same database.
      await tester.pumpWidget(const SizedBox());
      await openApp(tester);
      expect(await db.select(db.routineLogRows).get(), hasLength(after.length));
    });

    testWidgets('deleting the account removes everything and returns to '
        'Welcome', (tester) async {
      await openWithDemoMonth(tester);
      final c = container(tester)..listen(scanHistoryProvider, (_, _) {});
      await settle(tester);
      expect(c.read(scanHistoryProvider), hasLength(2));

      await go(tester, '/profile');
      await tap(tester, find.text('Delete my account'));
      await tap(tester, find.widgetWithText(TextButton, 'Delete everything'));
      await settle(tester, 10);

      expect(screen('welcome'), findsOneWidget);
      expect(await db.select(db.scanRows).get(), isEmpty);
      expect(await db.select(db.routineLogRows).get(), isEmpty);
      expect(await db.select(db.checkInRows).get(), isEmpty);
      expect(c.read(skinProfileControllerProvider).skinType, isNull);
      expect(await auth.currentSession(), isNull);
    });
  });
}
