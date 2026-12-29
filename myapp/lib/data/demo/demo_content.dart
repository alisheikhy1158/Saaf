import 'dart:typed_data';

import 'package:saaf/core/utils/solid_png.dart';
import 'package:saaf/data/repositories/real_product_catalog.dart';
import 'package:saaf/domain/entities/ai_routine_plan.dart';
import 'package:saaf/domain/entities/ai_skin_estimate.dart';
import 'package:saaf/domain/entities/budget_band.dart';
import 'package:saaf/domain/entities/check_in.dart';
import 'package:saaf/domain/entities/face_pose.dart';
import 'package:saaf/domain/entities/owned_product.dart';
import 'package:saaf/domain/entities/product.dart';
import 'package:saaf/domain/entities/sensitivity.dart';
import 'package:saaf/domain/entities/skin_concern.dart';
import 'package:saaf/domain/entities/skin_metric.dart';
import 'package:saaf/domain/entities/skin_profile.dart';
import 'package:saaf/domain/entities/skin_type.dart';

/// TEST APP ONLY: a believable month of using Saaf, for demos and grading
/// (`--dart-define=DEMO_DATA=true`). Everything is made up except the
/// products, which come from the app's catalogue of products sold in Pakistan.
/// The face photos are plain colour cards drawn here, never a real face.
class DemoContent {
  DemoContent(DateTime today)
    : today = DateTime(today.year, today.month, today.day);

  /// Midnight of the day the demo is loaded.
  final DateTime today;

  static const String name = 'Ayesha';
  static const int age = 24;

  static const SkinProfile profile = SkinProfile(
    skinType: SkinType.combination,
    concerns: {SkinConcern.darkSpots, SkinConcern.acne, SkinConcern.oiliness},
    sensitivity: Sensitivity.sometimes,
    safetyFlags: {},
    budget: BudgetBand.balanced,
  );

  /// The skin-weather city (a `PkCity` id).
  static const String city = 'lahore';

  // ── Face scans ──────────────────────────────────────────────────────────

  /// Two scans two weeks apart: the first one, then the latest.
  late final List<DemoScan> scans = [
    DemoScan(
      id: 'demo-scan-1',
      takenAt: today.subtract(const Duration(days: 16, hours: -9)),
      tone: (196, 160, 132),
      estimate: const AiSkinEstimate(
        usable: true,
        summary:
            'Oily T-zone with a few active breakouts on the chin and some '
            'dark marks on the cheeks.',
        metrics: [
          SkinMetric(
            kind: SkinMetricKind.darkSpots,
            amount: 0.62,
            confidence: Confidence.medium,
            seen: 'Several brown marks on both cheeks',
          ),
          SkinMetric(
            kind: SkinMetricKind.breakouts,
            amount: 0.55,
            confidence: Confidence.high,
            seen: 'Four or five red bumps on the chin',
          ),
          SkinMetric(
            kind: SkinMetricKind.oiliness,
            amount: 0.68,
            confidence: Confidence.medium,
            seen: 'Shine on the forehead and nose',
          ),
          SkinMetric(
            kind: SkinMetricKind.hydration,
            amount: 0.42,
            confidence: Confidence.low,
            seen: 'Cheeks look slightly tight',
          ),
        ],
      ),
    ),
    DemoScan(
      id: 'demo-scan-2',
      takenAt: today.subtract(const Duration(days: 2, hours: -9)),
      tone: (204, 170, 142),
      estimate: const AiSkinEstimate(
        usable: true,
        summary:
            'Calmer skin: fewer breakouts, less shine and the cheek marks '
            'are a little lighter.',
        metrics: [
          SkinMetric(
            kind: SkinMetricKind.darkSpots,
            amount: 0.5,
            confidence: Confidence.medium,
            seen: 'Cheek marks look lighter',
          ),
          SkinMetric(
            kind: SkinMetricKind.breakouts,
            amount: 0.32,
            confidence: Confidence.high,
            seen: 'One small bump on the chin',
          ),
          SkinMetric(
            kind: SkinMetricKind.oiliness,
            amount: 0.5,
            confidence: Confidence.medium,
            seen: 'Less shine on the nose',
          ),
          SkinMetric(
            kind: SkinMetricKind.hydration,
            amount: 0.6,
            confidence: Confidence.medium,
            seen: 'Cheeks look more even',
          ),
        ],
      ),
    ),
  ];

  // ── Products ────────────────────────────────────────────────────────────

  /// What the user already used before Saaf.
  late final List<OwnedProduct> owned = [
    OwnedProduct(
      name: 'Pond’s White Beauty Face Wash',
      step: ProductCategory.cleanser,
      pricePkr: 450,
      openedOn: today.subtract(const Duration(days: 40)),
      paoMonths: 12,
      lastsWeeks: 8,
    ),
    OwnedProduct(
      name: 'Nivea Soft Moisturising Cream',
      step: ProductCategory.moisturiser,
      pricePkr: 1800,
      openedOn: today.subtract(const Duration(days: 75)),
      paoMonths: 12,
      lastsWeeks: 12,
    ),
    OwnedProduct(
      name: 'Daneen Advance Sun Block SPF 60',
      step: ProductCategory.sunscreen,
      pricePkr: 1100,
      openedOn: today.subtract(const Duration(days: 20)),
      paoMonths: 12,
      lastsWeeks: 6,
    ),
  ];

  /// A catalogue product as Saaf AI's research returns it (ids start "ai-").
  static Product _product(String id) {
    final p = RealProductCatalog.products.firstWhere((p) => p.id == id);
    return Product(
      id: 'ai-${p.id}',
      name: p.name,
      category: p.category,
      pricePkr: p.pricePkr,
      times: p.times,
      ingredients: p.ingredients,
      fragranceFree: p.fragranceFree,
    );
  }

  static AiPick _pick(String id, String brand, String why, String reviews) =>
      AiPick(
        product: _product(id),
        brand: brand,
        why: why,
        reviews: reviews,
        sources: const [
          'https://derma.pk',
          'https://www.reddit.com/r/PakSkincare/',
        ],
      );

  /// Saaf AI's researched routine for [profile] (2 options per step).
  static final AiRoutinePlan plan = AiRoutinePlan(
    summary:
        'A simple routine for combination, acne-prone skin with dark marks: a '
        'gentle neem cleanser, niacinamide in the morning, azelaic acid at '
        'night, a light moisturiser and daily SPF.',
    picks: [
      _pick(
        'cleanser-himalaya-neem',
        'Himalaya',
        'Neem and turmeric clean oil without stripping the skin.',
        'Popular and cheap; reviewers say it controls shine.',
      ),
      _pick(
        'cleanser-garnier-neem',
        'Garnier',
        'A foaming neem wash for oily days.',
        'Some find it a little drying in winter.',
      ),
      _pick(
        'treatment-to-niacinamide-zinc',
        'The Ordinary',
        'Niacinamide calms oil and fades dark marks over weeks.',
        'Widely praised for oil control; can pill under sunscreen.',
      ),
      _pick(
        'treatment-to-azelaic',
        'The Ordinary',
        'Azelaic acid treats breakouts and marks; gentle enough for most.',
        'Reviewers notice smoother skin after a month.',
      ),
      _pick(
        'moisturiser-simple-light',
        'Simple',
        'A light, fragrance-free cream that will not clog pores.',
        'Liked by people with oily skin for summer.',
      ),
      _pick(
        'moisturiser-nivea-soft',
        'Nivea',
        'Cheaper and easy to find; a little richer.',
        'Good value; some find it heavy in humid weather.',
      ),
      _pick(
        'sunscreen-daneen-spf60',
        'Daneen',
        'High SPF at a low price, made in Pakistan.',
        'Leaves a slight white cast on some skin tones.',
      ),
      _pick(
        'sunscreen-kashees-glow',
        'Kashee’s',
        'A local SPF 50 with a matte finish.',
        'Liked for daily wear under makeup.',
      ),
    ],
    current: const [
      CurrentProductReview(
        name: 'Pond’s White Beauty Face Wash',
        verdict: ProductVerdict.replace,
        why: 'Whitening washes can irritate; a gentle neem wash is better.',
        replaceWith: 'Himalaya Purifying Neem Face Wash',
      ),
      CurrentProductReview(
        name: 'Nivea Soft Moisturising Cream',
        verdict: ProductVerdict.keep,
        why: 'Light enough for your skin; keep using it.',
      ),
      CurrentProductReview(
        name: 'Daneen Advance Sun Block SPF 60',
        verdict: ProductVerdict.keep,
        why: 'Good protection for daily use.',
      ),
    ],
  );

  // ── Habits ──────────────────────────────────────────────────────────────

  /// Whether the morning routine was done [daysAgo] days ago (most days).
  static bool morningDone(int daysAgo) => daysAgo % 9 != 4;

  /// Whether the night routine was done [daysAgo] days ago (a few misses).
  static bool nightDone(int daysAgo) => daysAgo % 5 != 2 && daysAgo % 13 != 7;

  /// Weekly check-ins since the first scan, getting better.
  late final List<CheckIn> checkIns = [
    for (final (week, feel, breakouts, outcome, note) in [
      (
        1,
        SkinFeel.same,
        BreakoutChange.fewSmall,
        CheckInOutcome.keepGoing,
        'Skin felt a bit dry after the azelaic acid.',
      ),
      (
        2,
        SkinFeel.lessOily,
        BreakoutChange.fewSmall,
        CheckInOutcome.onTrack,
        null,
      ),
      (3, SkinFeel.lessOily, BreakoutChange.none, CheckInOutcome.onTrack, null),
      (
        4,
        SkinFeel.lessOily,
        BreakoutChange.none,
        CheckInOutcome.onTrack,
        'Marks on my cheeks look lighter.',
      ),
    ])
      CheckIn(
        date: today.subtract(Duration(days: 29 - week * 7)),
        week: week,
        answers: CheckInAnswers(
          skinFeel: feel,
          breakouts: breakouts,
          note: note,
        ),
        outcome: outcome,
      ),
  ];
}

/// One demo face scan: its id, when it was taken, the card colour its photos
/// are drawn in, and Saaf AI's estimate of it.
class DemoScan {
  const DemoScan({
    required this.id,
    required this.takenAt,
    required this.tone,
    required this.estimate,
  });

  final String id;
  final DateTime takenAt;
  final (int, int, int) tone;
  final AiSkinEstimate estimate;

  /// A plain colour card for [pose] (slightly darker for the side views).
  Uint8List photo(FacePose pose) {
    final shade = pose == FacePose.front ? 0 : 12;
    final (r, g, b) = tone;
    return solidPng(
      width: 120,
      height: 160,
      red: r - shade,
      green: g - shade,
      blue: b - shade,
    );
  }
}
