import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/result.dart';
import '../../providers.dart';
import '../island/island_controller.dart';
import '../island/island_host.dart';
import '../widgets/name_dialog.dart';

/// Asks for a name and creates an empty playlist with it.
Future<void> createNewPlaylist(BuildContext context, WidgetRef ref) async {
  final library = ref.read(libraryRepositoryProvider);
  final name = await showPlaylistNameDialog(
    context,
    title: 'New playlist',
    confirmLabel: 'Save',
  );
  if (name == null) return;
  final result = await library.createPlaylist(name);
  if (result is Err<String> && context.mounted) {
    Islands.of(context)
        .show("Couldn't create playlist", kind: IslandKind.failure);
  }
}
