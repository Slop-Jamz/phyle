# Phyle

Peer-to-peer file transfer with a clean UI. One Flutter codebase
for **Windows, macOS, Android, and iOS**. No account, no upload, no
cloud copy of your files — they move directly between the two devices
over an encrypted WebRTC data channel.

Two ways to connect, labeled in the app exactly like this:

- **Nearby: same Wi-Fi, no code needed.** Devices find each other
  automatically over mDNS/Bonjour. Pick a device, send.
- **Code: different network.** The receiver shows a code
  like `ABCD-1234`; the sender types it. Free public message
  servers introduce the peers (encrypted), then step aside. No setup.

## Send text

Choose **Text** on the Send screen and paste or type. Phyle sends what the
open tab shows: files or text. The other device shows it with a **Copy** button and does not save
it. Versions before 0.4 receive it as `Text.txt`.

## Send without the app

People without Phyle can send to someone who has it, from any current
web browser: scan the QR code on the Receive screen, or open
**[slop-jamz.github.io/phyle](https://slop-jamz.github.io/phyle/)** and
type the code. Files still go straight to the receiver. The page is in
[`docs/`](docs/) and served by GitHub Pages.

It works the other way round too: choose files or text on the Send screen,
choose **Browser**, press **Show QR code**, and scan it with a phone. Browsers can take up to
500 MB at a time; between two Phyle apps there is no limit.

## Settings

Light, dark or automatic look, where received files go, sounds, and speed
limits for sending and receiving. **Always accept from this device** in the
question about an incoming file lets that device send without asking; both
devices need Phyle 2.0. Windows can also start Phyle at login and add it to
File Explorer's right-click menu, and Android has home screen widgets.

On Android, transfers go on in the background and with the screen off. A
notification shows the progress, and lets you accept incoming files. Phyle
also listens for 10 minutes after you leave its Receive screen, so you can
pass on the code.

## Download (Windows, 64-bit)

**[Download Phyle for Windows](https://github.com/Slop-Jamz/phyle/raw/main/download/Phyle-windows-x64.zip)**,
extract the whole folder, and run `Phyle.exe` on both PCs. To receive,
open **Receive** and click **Accept** when a file is offered.

The app is not code-signed, so SmartScreen may warn you: choose
**More info > Run anyway**. Allow **Private** networks when Windows
Firewall asks.

## Download (Mac, macOS 12 or newer)

**[Download Phyle for Mac](https://github.com/Slop-Jamz/phyle/raw/main/download/Phyle-macos.zip)**
(Apple chip and Intel), open the zip, and move `Phyle` to Applications.

The app is not checked by Apple, so macOS blocks it the first time. Try to
open it once, then go to **System Settings > Privacy & Security**, scroll
down, and click **Open Anyway**. Click **Allow** when it asks to find
devices on local networks. Received files go to **Downloads/Phyle**.

## Download (Android 10 or newer)

**[Download Phyle for Android](https://github.com/Slop-Jamz/phyle/raw/main/download/Phyle-android.apk)**
on your phone and open it. Android will ask you to allow installs from
your browser. Received files go to **Downloads/Phyle**.

Android, Windows and Mac send to each other, nearby or with a code.

## Build from source (Windows)

Prerequisites: Flutter (stable, current — this project wants
Flutter >= 3.47 / Dart ^3.14) and Visual Studio with the
"Desktop development with C++" workload. `flutter doctor` tells you
what's missing.

```powershell
cd phyle
flutter pub get
flutter run -d windows
```

Release build (a folder you can zip and share; `Phyle.exe` inside):

```powershell
flutter build windows --release
# -> build\windows\x64\runner\Release\Phyle.exe
```

First run, Windows Firewall will ask about network access — allow it
on **Private** networks or Nearby discovery and LAN transfers won't
work.

## Quick start (Android)

Prerequisites: Flutter + Android SDK (`flutter doctor`), phone with
USB debugging on (or wireless debugging), plugged in.

```powershell
cd phyle
flutter devices          # confirm your phone is listed
flutter run              # installs and launches on the phone
```

Release APK to sideload/share:

```powershell
flutter build apk --release
# -> build\app\outputs\flutter-apk\app-release.apk
```

macOS/iOS: same codebase, but building needs a Mac with Xcode
(`flutter run -d macos`, or open `ios/` in Xcode). iOS distribution to
other people needs the $99/year Apple Developer account + TestFlight;
there is no sideloading shortcut. macOS distribution outside your own
machine needs notarization (same developer account).

## First transfer to try

Nearby needs zero setup and proves the whole engine:

1. Run Phyle on your PC and your phone, same Wi-Fi.
2. On the phone, open **Receive**. It becomes visible automatically.
3. On the PC, open **Send**, drop a file on the window, tap the phone
   under **Nearby**, hit **Send**.
4. Accept on the phone. The file lands in `Downloads/Phyle/`
   (iOS: the app's documents folder, visible in the Files app).

## Code pairing (different networks)

Works out of the box. Both devices meet on free public MQTT brokers
(listed in [`lib/config.dart`](lib/config.dart)), several at once so one
being down does not matter. The meeting place and the encryption key are
both derived from the code. These brokers are run by third parties with
no uptime promise.

Prefer your own server? Deploy [`relay/`](relay/README.md) and build with
`--dart-define=PHYLE_RELAY=wss://...` for every device.

## How it works

```
Nearby:   mDNS browse/advertise -> direct LAN WebSocket signaling
Code:     room code -> public MQTT brokers, encrypted signaling
                              |
                    SDP offer/answer + ICE
                              |
              WebRTC data channel (DTLS-encrypted,
              mandatory in the protocol — only the two
              endpoints hold keys)
                              |
        offer -> accept/decline -> 64 KiB binary chunks
        with backpressure -> per-file saved acknowledgement
```

- Files stream from disk in chunks; they are never loaded whole into
  memory, so multi-GB files are fine in principle.
- The receiver sees the full file list and total size and must tap
  **Accept** before anything is written.
- Partial files from cancelled/failed transfers are deleted, never
  left looking whole. Received sizes are verified against the offer.
- History is stored only on-device (shared_preferences).

Layout:

```
lib/
  main.dart                  entry point
  config.dart                signaling URL + tunables (set the URL here)
  models.dart                files, devices, history, room codes
  signaling/                 introduction channels (public brokers, LAN, own relay)
  discovery/                 Nearby mDNS behind an interface (bonsoir)
  transfer/                  WebRTC peer session + transfer protocol
  state/phyle_controller.dart  orchestration / app state
  ui/                        Send / Receive / History, Apple-like shell
relay/                       Cloudflare Worker signaling relay + deploy notes
```

## What's real vs stubbed

Verified on the build machine (Flutter 3.50.3 / Dart 3.14.3):
`flutter pub get` resolves, `flutter analyze` reports **no issues**,
`flutter test` passes (room codes, filename sanitizing, formatting,
history round-trip), and `relay/worker.js` passes a Node syntax check.

**Not yet verified:** no native Windows/Android/macOS/iOS build or
on-device transfer has happened yet — first device run is the next
step, and plugin/native quirks (especially mDNS per platform) may
need small fixes. Nothing below is claimed working beyond the checks
above.

Real (implemented, pending device verification):

- WebRTC data-channel transfer with chunking, backpressure,
  progress/speed/ETA, accept/decline, cancel, size verification.
- Room-code signaling via public MQTT brokers (or your own relay).
- Nearby mDNS discovery (bonsoir) + direct LAN signaling, no relay.
- Drag-and-drop (desktop), file picker (all platforms), QR display
  of the receive code, local history, light/dark, responsive
  sidebar/tab-bar shell.

Stubbed / not in v1:

- **QR scanning** — the code is displayed as a QR, but there's no
  scanner yet; type the code.
- **No TURN relay.** STUN only. On hostile NATs (some mobile carriers
  with CGNAT, strict corporate networks) a direct connection may
  fail; the app times out with an explanation instead of silently
  routing through a server. Adding TURN is a config + hosting-cost
  decision, deliberately deferred.
- **No resume.** Interrupted transfers restart from zero.
- **No folders** — files only (zip a folder first).
- **One transfer at a time**, one sender per receiver.
- **No share-sheet integration** (Android/iOS "Share -> Phyle") yet.
- **iOS background limits are real:** keep Phyle open during a
  transfer; iOS will suspend it in the background. Android likewise
  has no foreground-service keepalive in v1, so keep the app open
  for big sends.

## Honest limitations

- **Encryption:** in transit, yes — WebRTC data channels are
  DTLS-encrypted by specification, end-to-end between the two
  devices. At rest, no — received files are ordinary files in
  Downloads. On the code path, the public
  brokers see IP addresses, timing and encrypted introductions; they
  cannot see the code, file names or contents.
- **Nearby discovery** can be blocked by guest Wi-Fi / AP isolation /
  VPNs, and iOS/macOS require the Local Network permission (the user
  can deny it). When Nearby finds nothing, the code path is the
  fallback — that's why both exist.
- **Android save location** is `Downloads/Phyle/` via path_provider;
  exact placement can vary by Android version/OEM. If a file isn't
  where you expect, check the History tab — received entries record
  the saved path.
- **Dependency pins worth knowing:** `bonsoir` is pinned to exactly
  7.1.5 because 7.1.6+ conflicts with `desktop_drop` 0.8.4 over the
  `dbus` package; `file_picker` is on the 10.x line whose API this
  code was written against. Both are safe to revisit when upgrading.

## Privacy in one paragraph

No account, no analytics, no ads, no server copy of anything. The code
path uses public message brokers to introduce the two devices, with
encrypted messages. Nearby mode uses no server at all.
