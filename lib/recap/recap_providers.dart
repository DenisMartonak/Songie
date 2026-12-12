import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers.dart';

/// December 6 to 31, on the device's calendar.
bool isRecapSeason(DateTime now) =>
    now.month == DateTime.december && now.day >= 6;

/// The least listening a year needs for a recap.
const Duration kRecapMinimum = Duration(minutes: 30);

/// How much was heard in a calendar year.
final heardInYearProvider = FutureProvider.autoDispose.family<Duration, int>(
  (ref, year) => ref.watch(statsRepositoryProvider).heardIn(year),
);

/// Whether this year's recap is offered now. Out of season nothing is read.
final recapReadyProvider = FutureProvider.autoDispose<bool>((ref) async {
  final now = ref.watch(nowProvider)();
  if (!isRecapSeason(now)) return false;
  return await ref.watch(heardInYearProvider(now.year).future) >= kRecapMinimum;
});
