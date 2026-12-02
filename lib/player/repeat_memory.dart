import 'dart:async';

import 'player_service.dart';

/// The repeat mode [rememberRepeat] saved as [text]; off for anything else.
RepeatMode savedRepeat(String? text) =>
    RepeatMode.values.asNameMap()[text] ?? RepeatMode.off;

/// Saves the repeat mode as the user changes it from [initial]. While
/// [isGuest], a Listen together guest's player follows the host's mode, which
/// is not this user's choice and is not saved.
StreamSubscription<RepeatMode> rememberRepeat(
  Stream<RepeatMode> modes, {
  required RepeatMode initial,
  required bool Function() isGuest,
  required Future<void> Function(String mode) write,
}) {
  var last = initial;
  return modes.listen((m) {
    if (m == last) return;
    last = m;
    if (!isGuest()) unawaited(write(m.name));
  });
}
