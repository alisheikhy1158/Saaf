// Covers: course requirements "integration testing" and "Generative / Agentic
// AI". The real chain across all three layers: a finished face scan (photo
// store + database) → Saaf AI's skin estimate (use case + HTTP client) → Saaf
// AI's web-researched routine plan → the routine the user follows, saved in
// the database. Only the server is replaced, by a fake that answers in the
// real server's format (backend/ai-proxy). Also checks what is sent: never
// the user's name, phone or health answers.
import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:saaf/core/utils/solid_png.dart';
import 'package:saaf/data/demo/demo_content.dart';
import 'package:saaf/data/local/app_database.dart';
import 'package:saaf/data/repositories/fake_auth_repository.dart';
import 'package:saaf/data/services/ai_routine_plan_json.dart';
import 'package:saaf/data/services/http_ai_coach_service.dart';
import 'package:saaf/data/services/web/in_memory_photo_store.dart';
import 'package:saaf/domain/entities/budget_band.dart';
import 'package:saaf/domain/entities/completed_scan.dart';
import 'package:saaf/domain/entities/face_pose.dart';
import 'package:saaf/domain/entities/safety_flag.dart';
import 'package:saaf/domain/entities/skin_concern.dart';
import 'package:saaf/domain/entities/skin_profile.dart';
import 'package:saaf/domain/entities/skin_type.dart';
import 'package:saaf/domain/services/auth_token_provider.dart';
import 'package:saaf/presentation/providers/ai_providers.dart';
import 'package:saaf/presentation/providers/ai_routine_providers.dart';
import 'package:saaf/presentation/providers/analysis_providers.dart';
import 'package:saaf/presentation/providers/auth_providers.dart';
import 'package:saaf/presentation/providers/database_providers.dart';
import 'package:saaf/presentation/providers/locale_controller.dart';
import 'package:saaf/presentation/providers/progress_providers.dart';
import 'package:saaf/presentation/providers/routine_providers.dart';
import 'package:saaf/presentation/providers/scan_providers.dart';
import 'package:saaf/presentation/providers/settings_providers.dart';
import 'package:saaf/presentation/providers/skin_profile_providers.dart';

class _Tokens implements AuthTokenProvider {
  @override
  Future<String?> idToken() async => 'test-token';
}

/// The AI server, answering like backend/ai-proxy does.
class _FakeServer {
  final requests = <http.Request>[];

  late final client = MockClient((request) async {
    requests.add(request);
    final reply = switch (request.url.path) {
      '/v1/skin' => {
        'usable': true,
        'summary': 'Oily T-zone with a few breakouts.',
        'metrics': {
          'darkSpots': {'score': 0.6, 'confidence': 'medium', 'seen': 'marks'},
          'breakouts': {'score': 0.5, 'confidence': 'high', 'seen': 'chin'},
          'oiliness': {'score': 0.7, 'confidence': 'medium', 'seen': 'nose'},
          'hydration': {'score': 0.4, 'confidence': 'low', 'seen': 'cheeks'},
        },
      },
      '/v1/routine' => AiRoutinePlanJson.encode(DemoContent.plan),
      _ => null,
    };
    return reply == null
        ? http.Response('{"error":"not_found"}', 404)
        : http.Response.bytes(
            utf8.encode(jsonEncode(reply)),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
  });

  List<http.Request> to(String path) => [
    for (final r in requests)
      if (r.url.path == path) r,
  ];
}

void main() {
  late AppDatabase db;
  late _FakeServer server;
  late InMemoryPhotoStore photos;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    server = _FakeServer();
    photos = InMemoryPhotoStore();
  });
  tearDown(() => db.close());

  ProviderContainer start() {
    final ai = HttpAiCoachService(
      baseUrl: 'https://ai.test',
      tokens: _Tokens(),
      client: server.client,
    );
    final c = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        authRepositoryProvider.overrideWithValue(FakeAuthRepository()),
        photoStoreProvider.overrideWithValue(photos),
        aiSkinServiceProvider.overrideWithValue(ai),
        aiProductServiceProvider.overrideWithValue(ai),
      ],
    );
    addTearDown(c.dispose);
    c
      ..listen(scanHistoryProvider, (_, _) {})
      ..listen(skinProfileControllerProvider, (_, _) {})
      ..listen(aiConsentStateProvider, (_, _) {})
      ..listen(localeControllerProvider, (_, _) {});
    return c;
  }

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 100));

  const profile = SkinProfile(
    skinType: SkinType.combination,
    concerns: {SkinConcern.acne, SkinConcern.darkSpots},
    budget: BudgetBand.balanced,
    safetyFlags: {SafetyFlag.pregnantOrBreastfeeding},
  );

  /// A new user with quiz answers, Saaf AI turned on and one finished scan.
  Future<CompletedScan> setUpUser(ProviderContainer c) async {
    await c.read(skinProfileRepositoryProvider).save(profile);
    c.read(skinProfileControllerProvider.notifier).set(profile);
    await c.read(aiConsentStateProvider.notifier).give();
    await c
        .read(settingsRepositoryProvider)
        .write(SettingNames.name, 'Ayesha Khan');

    final front = (await photos.save(
      scanId: 'scan-1',
      pose: FacePose.front,
      bytes: solidPng(width: 64, height: 80, red: 200, green: 160, blue: 130),
    )).valueOrNull!;
    final scan = CompletedScan(
      id: 'scan-1',
      takenAt: DateTime(2026, 12, 28, 9),
      photos: [front],
    );
    c.read(scanHistoryProvider.notifier).add(scan);
    await settle();
    return scan;
  }

  test('scan → Saaf AI estimate → researched plan → routine, saved', () async {
    final c = start();
    final scan = await setUpUser(c);

    // 1. The front photo goes to Saaf AI and comes back as four scores.
    final estimated = await c
        .read(aiSkinEstimatesProvider.notifier)
        .analyse(scan, languageCode: 'en');
    expect(estimated.isOk, isTrue);
    expect(server.to('/v1/skin'), hasLength(1));
    final analysis = await c.read(skinAnalysisProvider.future);
    expect(analysis?.metrics, hasLength(4));

    // 2. With a scan analysed, Saaf AI researches the routine once.
    c.listen(aiRoutinePlanControllerProvider, (_, _) {});
    final plan = await c.read(aiRoutinePlanControllerProvider.future);
    expect(plan?.picks, isNotEmpty);
    expect(server.to('/v1/routine'), hasLength(1));
    final sent = jsonDecode(server.to('/v1/routine').single.body) as Map;
    expect((sent['scan'] as Map)['oiliness'], 0.7);

    // 3. The routine is built on the phone from the plan and the answers.
    final routine = await c.read(routineProvider.future);
    expect(routine.morning, isNotEmpty);
    expect(routine.night, isNotEmpty);
    // Pregnant or breastfeeding: no retinoid-type actives are put in.
    for (final step in [...routine.morning, ...routine.night]) {
      expect(step.product.avoidInPregnancy, isFalse);
    }

    // 4. Everything is in the database.
    final settings = await db.select(db.settingRows).get();
    expect(
      settings.map((r) => r.name),
      containsAll([SettingNames.aiSkinEstimates, SettingNames.aiRoutinePlan]),
    );
  });

  test('a restart uses the saved plan: no second web research', () async {
    final first = start();
    final scan = await setUpUser(first);
    await first
        .read(aiSkinEstimatesProvider.notifier)
        .analyse(scan, languageCode: 'en');
    first.listen(aiRoutinePlanControllerProvider, (_, _) {});
    await first.read(aiRoutinePlanControllerProvider.future);
    expect(server.to('/v1/routine'), hasLength(1));

    final second = start();
    await settle();
    second.listen(aiRoutinePlanControllerProvider, (_, _) {});
    expect(
      await second.read(aiRoutinePlanControllerProvider.future),
      isNotNull,
    );
    expect(server.to('/v1/routine'), hasLength(1));
  });

  test('privacy: the server never gets the name, phone, token in the body or '
      'health answers', () async {
    final c = start();
    final scan = await setUpUser(c);
    await c
        .read(aiSkinEstimatesProvider.notifier)
        .analyse(scan, languageCode: 'en');
    c.listen(aiRoutinePlanControllerProvider, (_, _) {});
    await c.read(aiRoutinePlanControllerProvider.future);

    expect(server.requests, isNotEmpty);
    for (final request in server.requests) {
      expect(request.url.scheme, 'https');
      expect(request.headers['authorization'], 'Bearer test-token');
      final body = request.body.toLowerCase();
      expect(body, isNot(contains('ayesha')));
      expect(body, isNot(contains('+92')));
      expect(body, isNot(contains('test-token')));
      expect(body, isNot(contains('pregnan')));
      expect(body, isNot(contains('safety')));
    }
  });

  test('without Saaf AI turned on nothing is sent', () async {
    final c = start();
    final scan = await setUpUser(c);
    await c.read(aiConsentStateProvider.notifier).withdraw();
    final result = await c
        .read(aiSkinEstimatesProvider.notifier)
        .analyse(scan, languageCode: 'en');
    expect(result.isOk, isFalse);
    c.listen(aiRoutinePlanControllerProvider, (_, _) {});
    expect(await c.read(aiRoutinePlanControllerProvider.future), isNull);
    expect(server.requests, isEmpty);
  });
}
