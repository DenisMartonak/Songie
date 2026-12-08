import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../account/account_service.dart';
import '../../providers.dart';
import '../../remote/remote_protocol.dart';
import '../../theme/app_theme.dart';
import '../widgets/app_menu.dart';

/// The button that opens the device picker; absent signed out. Accent while
/// another device is being controlled.
class DevicesButton extends ConsumerWidget {
  const DevicesButton({this.iconSize = 20, this.color, super.key});

  final double iconSize;

  /// The idle colour; the muted text colour when null.
  final Color? color;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final signedIn = ref.watch(accountStateProvider).value is SignedIn;
    if (!signedIn) return const SizedBox.shrink();
    // Watched so the picker opens with the devices already known.
    ref.watch(remoteDevicesProvider);
    final colors = Theme.of(context).extension<SongiesColors>()!;
    final linked = ref.watch(remoteLinkProvider.select((l) => l.value != null));
    return IconButton(
      key: const Key('devices.button'),
      tooltip: 'Devices',
      iconSize: iconSize,
      color: linked ? colors.accent : (color ?? colors.mutedText),
      icon: const Icon(Icons.devices_rounded),
      onPressed: () => showDevicesPicker(context, ref),
    );
  }
}

/// What the picker returns for This device (a cancelled picker returns null).
const Object _thisDevice = Object();

/// Opens the picker over [context]'s widget, like the other menus: a card at
/// the button on desktop, a bottom sheet on a phone (SON-52). Picking a
/// device controls it; This device goes back to this one.
Future<void> showDevicesPicker(BuildContext context, WidgetRef ref) async {
  // The widget that opened the picker can go while it is open (the strip
  // when the link ends): use the container, which outlives it.
  final container = ProviderScope.containerOf(context);
  final controller = container.read(remoteControllerProvider);
  if (controller == null) return;
  Object? choice;
  final chosen = await showMenuPanel<VoidCallback>(
    context,
    anchor: menuAnchorOf(context),
    sheetKey: const Key('devices.sheet'),
    cardKey: const Key('devices.card'),
    // Watched while it is open: devices come and go, and right after the
    // app is opened the others aren't known yet (SON-51).
    child: Consumer(
      builder: (context, ref, _) => _panel(
        devices: ref.watch(remoteDevicesProvider).value ?? const [],
        linked: ref.watch(
          remoteLinkProvider.select((l) => l.value?.device.deviceId),
        ),
        // In a room (hosting or guesting) this device controls no other one.
        inRoom: ref.watch(inRoomProvider),
        choose: (c) => choice = c,
      ),
    ),
  );
  chosen?.call();
  if (choice == null) return;
  // Another account (or none) since the picker opened: do nothing.
  if (container.read(remoteControllerProvider) != controller) return;
  if (choice == _thisDevice) {
    controller.deselect();
  } else if (choice case final RemotePresence d
      when !container.read(inRoomProvider)) {
    await selectRemote(container.read(playerServiceProvider), controller, d);
  }
}

const _updateHint = 'Update Songies to control this device';
const _inRoomHint = 'In a Listen together room';
const _leaveRoomHint = 'Leave the room to control another device';

/// A device in a room takes no remote control, and this device in a room
/// controls none.
bool _available(RemotePresence d, bool inRoom) =>
    !inRoom && d.compatible && !d.inRoom;

String? _subtitle(RemotePresence d, bool inRoom) => inRoom
    ? _leaveRoomHint
    : !d.compatible
    ? _updateHint
    : d.inRoom
    ? _inRoomHint
    : (d.playing ? d.title : null);

/// A phone or a computer, from the platform a device says it runs on.
IconData _iconFor(String platform) => switch (platform) {
  'android' || 'ios' => Icons.smartphone_rounded,
  _ => Icons.computer_rounded,
};

Widget _panel({
  required List<RemotePresence> devices,
  required String? linked,
  required bool inRoom,
  required void Function(Object) choose,
}) => MenuPanel(
  title: 'Devices',
  rows: [
    MenuEntry(
      key: const Key('devices.thisDevice'),
      icon: _iconFor(Platform.operatingSystem),
      label: 'This device',
      selected: linked == null,
      onChosen: () => choose(_thisDevice),
    ),
    if (devices.isEmpty)
      MenuEntry(
        key: const Key('devices.none'),
        icon: Icons.devices_other_rounded,
        label: 'No other devices online',
        detail: 'Open Songies on another device, signed in to this account',
        enabled: false,
        onChosen: () {},
      ),
    for (final d in devices)
      MenuEntry(
        key: Key('devices.device.${d.deviceId}'),
        icon: _iconFor(d.platform),
        label: d.name,
        detail: _subtitle(d, inRoom),
        selected: linked == d.deviceId,
        enabled: _available(d, inRoom),
        onChosen: () => choose(d),
      ),
  ],
);
