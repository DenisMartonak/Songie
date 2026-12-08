# The watch app

A remote for Songies on the phone (SON-24), for Wear OS 3 and newer: Galaxy
Watch 4 and later. It shows what plays, with play, pause, next and previous,
and plays from your playlists and recently played songs. The song's cover is
behind the player, and turning the bezel or crown there changes the phone's
media volume. The sound comes from the phone.

The code is in `android/wear` (the watch) and `lib/watch` plus
`WatchPlugin.kt` (the phone). The messages between them are described in
`lib/watch/watch_host.dart`.

## Installing it

The watch app isn't in the Play Store, so it is installed from a computer
over Wi-Fi. The computer needs `adb` (Android's platform-tools), and the watch
and the computer must be on the same Wi-Fi network.

1. Install the same version of Songies on the phone. Both must come from the
   same place (the GitHub release): they only talk when signed with the same
   key.
2. On the watch, open **Settings > About watch > Software information** and tap
   **Software version** until it says developer mode is on.
3. Open **Settings > Developer options**, turn on **ADB debugging**, then
   **Wireless debugging**.
4. Tap **Pair new device**. The watch shows a code and an address. On the
   computer:

   ```
   adb pair ADDRESS:PORT CODE
   ```

5. Back on the Wireless debugging screen there is another address and port.
   Connect to that and install:

   ```
   adb connect ADDRESS:PORT
   adb -s ADDRESS:PORT install -r songies-watch-VERSION.apk
   ```

6. Turn **Wireless debugging** off again: it drains the battery.

An update is installed the same way, from step 5 (the pairing is kept).

## When it doesn't connect

- **Can't reach Songies on your phone:** the line under it says why:
  - *No phone is connected to this watch:* the watch has lost its phone
    (Bluetooth off, or the Galaxy Wearable app isn't connected).
  - *PHONE is connected, but no Songies signed with the same key answers on
    it:* the phone has no Songies, an older one, or one from somewhere else
    than the watch app (a debug build).
  - *Play services error N (NAME)* or *Sending to the phone failed:* Google
    Play services on the watch refused. The watch's log has the details
    (`adb logcat -s Songies`).
- **Songies is closed on your phone:** open it there, or tap **Open on phone**.

## Building

```
cd android
./gradlew :wear:testDebugUnitTest :wear:assembleRelease
```

The APK is `build/wear/outputs/apk/release/wear-release.apk`. Without the
release key (`docs/releasing.md`) it is signed with the debug key, and then
only talks to a debug-signed phone app. With `SONGIES_SHOTS` set to a folder,
the tests also write pictures of the screens there.
