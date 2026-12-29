import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:saaf/domain/entities/completed_scan.dart';
import 'package:saaf/presentation/providers/progress_providers.dart';

part 'completed_scan.g.dart';

/// The most recent finished scan, for the results, routine and doctor report:
/// the last scan in the stored history, so it is still there after a restart.
@Riverpod(keepAlive: true)
class CompletedScanNotifier extends _$CompletedScanNotifier {
  @override
  CompletedScan? build() => ref.watch(scanHistoryProvider).lastOrNull;

  void set(CompletedScan scan) => state = scan;
}
