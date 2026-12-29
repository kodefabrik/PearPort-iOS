> [!IMPORTANT]
> **This is PearPort for iOS, a standalone app that runs on the iPhone itself.**
> To control the location of an iPhone or iPad from your computer over USB or Wi-Fi, use [PearPort for desktop](https://github.com/kodefabrik/PearPort) for Windows, macOS and Linux.

<p align="center"><img src="docs/icon.png" width="128" alt="PearPort icon"></p>
<h1 align="center">PearPort for iOS</h1>
<p align="center">
  <b>GPS spoofing for iPhone, running on the iPhone itself.</b><br>
  No VPN tunnel, no Wi-Fi, no paid developer account, no jailbreak.<br>
  No need to install a separate app like LocalDevVPN or StosVPN.
</p>
<p align="center">
  <a href="#demo">Demo</a> ·
  <a href="#features">Features</a> ·
  <a href="#how-it-works">How It Works</a> ·
  <a href="#installation">Installation</a> ·
  <a href="#troubleshooting">Troubleshooting</a>
</p>

PearPort sets the location of the whole iPhone through `testmanagerd`, the service that iOS uses for automated app tests. Teleport anywhere, or plan a trip with several stops and let the iPhone drive it along real roads, at the speed limit and slower in curves. It works not just on Wi-Fi, but also on mobile data and in Airplane Mode.

## Demo

<table>
  <tr>
    <td width="33%"><img src="docs/media/teleport.avif" alt="Searching for a place in Nantes, teleporting there and dragging the pin to other streets"></td>
    <td width="33%"><img src="docs/media/trip.avif" alt="Drawing a trip with three rounds of a roundabout, then driving it"></td>
    <td width="33%"><img src="docs/media/change-course.avif" alt="Choosing new destinations while driving, then keeping the location"></td>
  </tr>
  <tr>
    <td valign="top"><b>Teleport</b><br>Search for a place and set it as the location. Drag the pin, and the location follows.</td>
    <td valign="top"><b>Plan and start a trip</b><br>Draw a route, and even repeat a roundabout if you like. The car speeds up to the limit and slows down for the roundabout.</td>
    <td valign="top"><b>Change course in real time</b><br>Press Change during the simulation and pick a new destination while the car keeps driving. End the trip with Stay Here, and the location stays as a pin.</td>
  </tr>
</table>

## No VPN Tunnel

Other location apps for iPhone, such as [Roam Control](https://github.com/seanhowarthdev/Roam-Control), don't work on mobile data alone. They reach Apple's developer services over a network connection from the iPhone to itself, and that needs Wi-Fi, a VPN tunnel such as [LocalDevVPN](https://github.com/jkcoxson/LocalDevVPN) or [StosVPN](https://github.com/SideStore/StosVPN), or both. Every such tunnel requires Apple's Network Extension entitlement and a paid developer account for 99 USD a year, paid by the user or by the publisher of the tunnel app. LocalDevVPN was taken down from the App Store in December 2026.

PearPort talks to `testmanagerd` over XPC, inside iOS. It is the first public repository known to set the location without a VPN tunnel, Wi-Fi or a paid developer account.[^1]

## Features

### Location

- **Teleport:** touch and hold the map, search for a place, or enter coordinates such as `48.8584, 2.2945`
- **Drag the Pin:** the location follows to where you drop it
- **Search on the Way:** find a place during a trip and add it as the next stop

### Routes

PearPort has one of the most complex route systems of any location app:

- **Multi-Part Trips:** drive to a roundabout, circle it three times, wait 20 minutes in a supermarket parking lot and walk home. Each part has its own speed, rounds and waiting time
- **Real Roads:** Apple Maps directions for walking, cycling and driving
- **Loops:** tap an earlier point to close a loop. Points up to 60 m beside the road are moved onto it
- **There and Back:** cycling and driving routes get separate directions for the way back, because of one-way streets
- **Repeat:** 1 to 999 rounds, or endless
- **Speed Limits:** estimated for every stretch of road, from 30 to 130 km/h, based on Apple's travel time and the distance between turns
- **Curves and Roundabouts:** brakes at 2.2 m/s², turns at up to 3 m/s² and accelerates at 1.8 m/s²
- **Natural Speed:** varies by up to 2.6 km/h at 40 km/h, and by 1 km/h from 90 km/h
- **Change on the Way:** add stops, switch from driving to walking, or press **Change** to replace everything ahead. The part already travelled stays fixed, so the location doesn't jump
- **Turning Back:** a car drives on to the next side street or round the block instead of turning on the spot
- **Speeds:** walk (6 km/h), run (12 km/h), ride (20 km/h), drive (50 km/h or speed limits), or custom from 1 to 15,000 km/h, also in mph

### App

- **Native:** SwiftUI, MapKit and Liquid Glass, with Standard, Hybrid and Satellite maps and dark mode
- **Background:** the trip continues while you use other apps
- **GeoJSON:** save trips with their speeds, rounds and waiting times, and open routes from PearPort for desktop
- **Privacy:** no account, no analytics, no server. Maps, search and directions come from Apple

## How It Works

1. PearPort loads `XCUIAutomation.framework` from Apple's developer image, which is installed once
2. It opens an `XCTRunnerDaemonSession`, the XPC connection to `testmanagerd`
3. It turns on UI automation. iOS asks for the passcode the first time after a restart
4. It calls `setSimulatedLocation:`, and iOS reports that location to every app
5. During a trip, it sends one position per second with speed and direction, timed halfway between two GPS readings
6. **Stop** closes the session, and `testmanagerd` restores the real location

`testmanagerd` accepts any app signed with the `get-task-allow` entitlement, which every development build has, including those from a free Apple account. Appium's WebDriverAgent sets the location of test devices through the same service.

## Installation

**Requirements**

- iPhone with **iOS 27.0 or newer**, tested on iOS 27.2.1
- Computer with Windows, macOS or Linux, and a USB cable. Windows also needs [iTunes](https://apple.co/ms)
- Apple account. A free one is enough, and a separate one is recommended

### Ready-made app

1. Download `PearPort.ipa` from the [latest release](https://github.com/kodefabrik/PearPort-iOS/releases/latest).

2. Connect the iPhone, unlock it and tap **Trust**. Open [iloader](https://github.com/nab138/iloader), sign in with your Apple account and choose **Import IPA**.

3. On the iPhone, turn on **Settings > Privacy & Security > Developer Mode** and restart it. Then trust your account in **Settings > General > VPN & Device Management**.

4. Install Apple's **developer image**. This needs [Python](https://www.python.org/downloads/) 3.9 or newer.

   **Windows**
   ```
   py -m venv pearport
   pearport\Scripts\pip install pymobiledevice3
   pearport\Scripts\pymobiledevice3 mounter auto-mount
   ```
   **macOS and Linux**
   ```
   python3 -m venv pearport
   pearport/bin/pip install pymobiledevice3
   pearport/bin/pymobiledevice3 mounter auto-mount
   ```
   The image contains the service that sets the location. [pymobiledevice3](https://github.com/doronz88/pymobiledevice3) installs it.

5. Unplug the cable, open PearPort and touch and hold the map.

### Build on macOS

1. Install [Xcode 27.3](https://developer.apple.com/download/all/), and Rust with [rustup](https://rustup.rs). Then get the code:
   ```bash
   git clone https://github.com/kodefabrik/PearPort-iOS.git
   ```

2. Open `PearPort.xcodeproj`. Under **Signing & Capabilities**, choose your Apple account as the **Team**.

3. Connect the iPhone, unlock it and tap **Trust**. Turn on **Settings > Privacy & Security > Developer Mode** and restart it.

4. Choose the iPhone at the top of the Xcode window and press **Run**. Xcode also installs Apple's developer image on the iPhone.

5. On the iPhone, trust your account in **Settings > General > VPN & Device Management**.

6. Unplug the cable, open PearPort and touch and hold the map.

### Build on Linux

Needs a 64-bit Intel or AMD computer with [Docker](https://docs.docker.com/engine/install/), `usbmuxd` and 10 GB of free space. Xcode itself doesn't run on Linux: PearPort takes the iOS SDK out of the `.xip` of [Xcode 27.3](https://developer.apple.com/download/all/), and [xtool](https://github.com/xtool-org/xtool) signs and installs the app. xtool sends your password to Apple and keeps the login in `~/.local/share/pearport-ios`.

1. Get the code, set up the build environment and sign in with the Apple account:
   ```bash
   git clone https://github.com/kodefabrik/PearPort-iOS.git
   cd PearPort-iOS
   ./build.sh sdk ~/Downloads/Xcode_27.3.xip   # path to the downloaded file
   ./build.sh login
   ```

2. Connect the iPhone, unlock it, tap **Trust**, and install PearPort:
   ```bash
   ./build.sh
   ```

3. On the iPhone, turn on **Settings > Privacy & Security > Developer Mode** and restart it. Then trust your account in **Settings > General > VPN & Device Management**.

4. Install Apple's developer image:
   ```bash
   ./build.sh image
   ```

5. Unplug the cable, open PearPort and touch and hold the map.

### Renewal

Apps signed with a free Apple account expire after 7 days. To renew PearPort, import `PearPort.ipa` in iloader again, press **Run** in Xcode or run `./build.sh` again. The developer image stays installed.

## Troubleshooting

| Problem | Fix |
|---|---|
| "Developer Image Missing" | Connect the iPhone and repeat step 4 of the [installation](#ready-made-app). If you built PearPort yourself, press **Run** in Xcode or run `./build.sh image` on Linux. This can happen after an iOS update |
| "Automation Running, Hold Both Volume Buttons to Stop" covers the screen | Hold both volume buttons. A fixed location stays, a trip pauses until you press **Continue** |
| "Passcode Needed" | Teleport again and enter the passcode. iOS asks once after every restart |
| The real location is back | PearPort was swiped away in the app switcher. Keep it open in the background |
| "Untrusted Developer" | Trust your account in **Settings > General > VPN & Device Management** |
| PearPort no longer opens | The 7 days are over. See [Renewal](#renewal) |
| `No iPhone found` | Reconnect the cable, unlock the iPhone and tap **Trust**. Check that `usbmuxd` is installed |
| The clock shows another time zone | Turn off **Settings > General > Date & Time > Set Automatically** |

## Limitations

- **Detection:** iOS marks the location as simulated, and apps can check for it. The same applies to Xcode, to tools based on pymobiledevice3 and to most other mock location apps for iOS
- **Private API:** Apple can change `testmanagerd` in any iOS update

## Architecture

```
Sources/PearPort/       The app: SwiftUI views, map, search and route planner
  TestService.swift     The connection to testmanagerd
  Directions.swift      Roads and turns from Apple Maps
PearPortKit/            Trip engine: movement, speeds and GeoJSON, with its own tests
core/                   Rust library that installs the developer image
PearPort.xcodeproj      Xcode project for macOS
docker/, build.sh       Build environment for Linux
```

| Dependency | Purpose |
|---|---|
| [xtool](https://github.com/xtool-org/xtool) | Builds, signs and installs the app on Linux |
| [idevice](https://github.com/jkcoxson/idevice) | Installs Apple's developer image, downloaded from [DeveloperDiskImage](https://github.com/doronz88/DeveloperDiskImage). PearPort sets the location without idevice |

Tests on Linux, or on a Mac with `swift test` in `PearPortKit/` and `cargo test --lib` in `core/`:

```bash
./build.sh compile   # build without an iPhone or an Apple account
./build.sh test      # run the tests
```

**Planned:** joystick, favourites, recent places and GPX files.

## License

[Elastic License 2.0](LICENSE). PearPort is not affiliated with Apple. Apple, iPhone and Xcode are trademarks of Apple Inc.

The licenses of the libraries inside the app are in **Settings > Apps > PearPort > Licenses** on the iPhone.

[^1]: Based on a review of public projects on 29 December 2026.
