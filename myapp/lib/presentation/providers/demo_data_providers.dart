import 'dart:convert';

import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:saaf/core/config/env.dart';
import 'package:saaf/data/demo/demo_content.dart';
import 'package:saaf/data/services/ai_routine_plan_json.dart';
import 'package:saaf/data/services/ai_skin_estimate_json.dart';
import 'package:saaf/domain/entities/completed_scan.dart';
import 'package:saaf/domain/entities/face_pose.dart';
import 'package:saaf/domain/entities/owned_product.dart';
import 'package:saaf/domain/entities/product.dart';
import 'package:saaf/domain/entities/stored_photo.dart';
import 'package:saaf/domain/repositories/routine_log_repository.dart';
import 'package:saaf/presentation/providers/ai_chat_controller.dart';
import 'package:saaf/presentation/providers/ai_providers.dart';
import 'package:saaf/presentation/providers/ai_routine_providers.dart';
import 'package:saaf/presentation/providers/analysis_providers.dart';
import 'package:saaf/presentation/providers/check_in_providers.dart';
import 'package:saaf/presentation/providers/completed_scan.dart';
import 'package:saaf/presentation/providers/consent_providers.dart';
import 'package:saaf/presentation/providers/database_providers.dart';
import 'package:saaf/presentation/providers/home_providers.dart';
import 'package:saaf/presentation/providers/life_providers.dart';
import 'package:saaf/presentation/providers/locale_controller.dart';
import 'package:saaf/presentation/providers/onboarding_status.dart';
import 'package:saaf/presentation/providers/profile_providers.dart';
import 'package:saaf/presentation/providers/progress_providers.dart';
import 'package:saaf/presentation/providers/routine_providers.dart';
import 'package:saaf/presentation/providers/scan_providers.dart';
import 'package:saaf/presentation/providers/settings_providers.dart';
import 'package:saaf/presentation/providers/skin_profile_providers.dart';
import 'package:saaf/presentation/providers/weather_providers.dart';

part 'demo_data_providers.g.dart';

/// Whether this build offers demo data: only the test app
/// (`--dart-define=DEMO_DATA=true`), never a store build.
@Riverpod(keepAlive: true)
bool demoDataAvailable(Ref ref) => Env.demoData;

/// TEST APP ONLY: fills the app with a month of use ([DemoContent]) or
/// empties it again. Both keep the sign-in, the privacy consent and the
/// language. True while working.
@Riverpod(keepAlive: true)
class DemoDataController extends _$DemoDataController {
  @override
  bool build() => false;

  /// Replaces what is on the phone with the demo month. Saaf AI is turned on,
  /// but nothing is sent to it: its answers are part of the demo.
  Future<void> load() async {
    state = true;
    try {
      await _wipe();
      await _write(DemoContent(ref.read(clockProvider).now()));
      _refresh();
    } finally {
      if (ref.mounted) state = false;
    }
  }

  /// Removes the demo month (or anything else the user entered).
  Future<void> clear() async {
    state = true;
    try {
      await _wipe();
      _refresh();
    } finally {
      if (ref.mounted) state = false;
    }
  }

  Future<void> _wipe() async {
    final settings = ref.read(settingsRepositoryProvider);
    final consent = await ref.read(consentRepositoryProvider).current();
    final language = await settings.read(SettingNames.language);
    final reminders = await settings.read(SettingNames.reminders);

    final photos = ref.read(photoStoreProvider);
    for (final scan in await ref.read(scanHistoryRepositoryProvider).all()) {
      await photos.deleteScan(scan.id);
    }
    await ref.read(appDatabaseProvider)?.wipe();
    // In Chrome and tests the stores live in memory: new, empty ones.
    ref
      ..invalidate(skinProfileRepositoryProvider)
      ..invalidate(scanHistoryRepositoryProvider)
      ..invalidate(onboardingRepositoryProvider)
      ..invalidate(checkInRepositoryProvider)
      ..invalidate(routineLogRepositoryProvider)
      ..invalidate(consentRepositoryProvider);

    for (final name in SettingNames.personal) {
      await settings.write(name, null);
    }
    await ref.read(aiConsentStoreProvider).withdraw();
    await settings.write(SettingNames.language, language);
    await settings.write(SettingNames.reminders, reminders);
    if (consent != null) {
      await ref.read(consentRepositoryProvider).save(consent);
    }
  }

  Future<void> _write(DemoContent demo) async {
    final settings = ref.read(settingsRepositoryProvider);
    const profile = DemoContent.profile;

    await ref.read(skinProfileRepositoryProvider).save(profile);
    await ref.read(onboardingRepositoryProvider).setQuizDone(done: true);
    await settings.write(SettingNames.name, DemoContent.name);
    await settings.write(SettingNames.age, '${DemoContent.age}');
    await settings.write(SettingNames.weatherCity, DemoContent.city);

    // Face scans: photos, history and Saaf AI's estimates.
    final photos = ref.read(photoStoreProvider);
    final history = ref.read(scanHistoryRepositoryProvider);
    for (final scan in demo.scans) {
      final stored = <StoredPhoto>[];
      for (final pose in FacePose.values) {
        final saved = await photos.save(
          scanId: scan.id,
          pose: pose,
          bytes: scan.photo(pose),
        );
        if (saved.valueOrNull case final photo?) stored.add(photo);
      }
      await history.add(
        CompletedScan(id: scan.id, takenAt: scan.takenAt, photos: stored),
      );
    }
    await settings.write(
      SettingNames.aiSkinEstimates,
      jsonEncode({
        for (final scan in demo.scans)
          scan.id: AiSkinEstimateJson.encode(scan.estimate),
      }),
    );
    await ref.read(aiConsentStoreProvider).give();
    await settings.write(SettingNames.autoAnalyseScans, 'on');

    // Current products and Saaf AI's plan, saved under the key the plan
    // controller looks for, so it is used as it is (no web research).
    await settings.write(
      SettingNames.currentProducts,
      OwnedProduct.encodeList(demo.owned),
    );
    final owned = OwnedProduct.decodeList(OwnedProduct.encodeList(demo.owned));
    final plan = AiRoutinePlanJson.decode(
      AiRoutinePlanJson.encode(DemoContent.plan),
    )!;
    final latest = demo.scans.last;
    final key = AiRoutinePlanController.fingerprint(
      profile,
      latest.estimate.toAnalysis(scanId: latest.id, takenAt: latest.takenAt),
      AiRoutinePlanController.languageOf(
        ref.read(localeControllerProvider)?.languageCode,
      ),
      owned,
    );
    await settings.write(
      SettingNames.aiRoutinePlan,
      jsonEncode({'key': key, 'plan': AiRoutinePlanJson.encode(plan)}),
    );

    // A month of ticked steps (today: the morning only).
    final routine = routineFrom(profile, plan, owned, const {});
    final log = ref.read(routineLogRepositoryProvider);
    Future<void> tick(DateTime day, RoutineTime time) async {
      for (final step in routine.stepsFor(time)) {
        await log.setDone(day, routineStepKey(time, step.product), true);
      }
    }

    for (var daysAgo = 30; daysAgo >= 1; daysAgo--) {
      final day = demo.today.subtract(Duration(days: daysAgo));
      if (DemoContent.morningDone(daysAgo)) {
        await tick(day, RoutineTime.morning);
      }
      if (DemoContent.nightDone(daysAgo)) await tick(day, RoutineTime.night);
    }
    await tick(demo.today, RoutineTime.morning);

    final checkIns = ref.read(checkInRepositoryProvider);
    for (final checkIn in demo.checkIns) {
      await checkIns.save(checkIn);
    }
  }

  /// Every screen reads the stores again, all at once (so nothing is worked
  /// out from half old, half new data).
  void _refresh() {
    ref
      ..invalidate(skinProfileControllerProvider)
      ..invalidate(profileDetailsControllerProvider)
      ..invalidate(quizDoneProvider)
      ..invalidate(consentStatusProvider)
      ..invalidate(scanHistoryProvider)
      ..invalidate(completedScanProvider)
      ..invalidate(aiSkinEstimatesProvider)
      ..invalidate(autoAnalyseScansProvider)
      ..invalidate(aiConsentStateProvider)
      ..invalidate(aiChatControllerProvider)
      ..invalidate(currentProductsProvider)
      ..invalidate(routineChoicesProvider)
      ..invalidate(aiRoutinePlanControllerProvider)
      ..invalidate(weatherCityProvider)
      ..invalidate(introductionControllerProvider)
      ..invalidate(lifeEventControllerProvider)
      ..invalidate(ramadanModeProvider);
  }
}
