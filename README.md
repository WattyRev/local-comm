# Bridle

Bridle is an application for offline local voice chat, made for team kite flying so flyers can talk during synchronized performances.

One Android phone hosts a room. Phones on the same Wi-Fi, or on that phone's hotspot, can talk at the same time. Audio stays on the local network.

## Develop

The Flutter SDK for this machine is `~/development/flutter`. Add it to your PATH:

```sh
export PATH="$HOME/development/flutter/bin:$PATH"
```

`flutter run` and `flutter build apk` also need the Android SDK (Android Studio is the straightforward install). Until that is present, `flutter test` is the check that runs here.

```sh
flutter test
flutter run --profile
flutter build apk --release
```

The release APK is `build/app/outputs/flutter-apk/app-release.apk`. Install it on every phone before leaving home Wi-Fi. A phone-hosted hotspot has no way to download the file.

Day-to-day work on one phone uses USB debugging and `flutter run --profile`. Profile mode is the right mode for a call: a debug build adds enough overhead to make the delay sound worse than the real app. The other phones can install the release APK without developer mode. The first time, the Files app needs permission to install unknown apps.

## Try a room

1. Install the app on two or more Android phones.
2. Join the same Wi-Fi and unplug the router's internet.
3. One phone taps **Host a room** and reads out the code.
4. On the other phones, the host should appear under **Rooms nearby** on the home page. Tap it and enter the code. If it does not appear, tap the cog on the host to see its address and port, then open **Join Manually** and type those and the code.
5. Mute, leave, and lock the screen. Audio should keep going while the "Voice room is open" notification is up.
6. Turn the router off. On the host, tap the cog, then **Start a hotspot**. The other phones scan the Wi-Fi QR code. If Android hides the password, the app offers the system hotspot settings instead. The host can also turn on the phone's normal hotspot before hosting.
7. The app's hotspot has no internet. If Android asks, choose to stay connected to it.
8. Each other person should show **Connected**. **Cannot reach** means those phones cannot send audio directly to each other.

A VPN such as Tailscale can block the connection. If a phone cannot join or shows **Cannot reach**, turn the VPN off on both phones, or exclude Bridle in the VPN app.

## Listen and talk in a browser

People without the Android app (such as iPhone users) can listen to voice and shared music from a browser on the same Wi-Fi or hotspot, and can also speak using the second link.

1. On the host phone, tap the cog and scroll to **Listen in a browser**.
2. Share the link or have the listener scan the QR code. On a hotspot, scan **1. Join the Wi-Fi** first, then **2. Open the page**.
3. Allow local network access if the browser prompts for it, enter a name, and tap **Join**.

To talk as well, use the **Join and talk in a browser** QR code below it instead:

1. Open the link and accept the certificate warning (the host's certificate is self-signed; this is expected).
2. Tick **Join with microphone**, allow microphone access, enter a name, and tap **Join**.
3. The microphone starts muted; tap **Unmute microphone** to speak. The host can mute browser speakers like anyone else.

### Limits

- **Browser music:** browsers cannot share music yet; they can hear music shared by a phone.
- **iPhone (Safari):** tested on Wi-Fi and hotspot while locked, including resuming after ~3 minutes of silence and receiving shared music. Safari offers no way past the certificate warning, so iPhone speakers must use **Chrome**; Chrome has been tested talking while locked for several minutes, including alongside shared music from another device.
- **Android browsers:** Chrome stops sending the browser microphone a few seconds after the phone locks and resumes it when unlocked; it may also pause the tab after a few minutes of silence while locked. Android users should use the Bridle app instead.

