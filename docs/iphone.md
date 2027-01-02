# iPhone, the widget and CarPlay

Everything here needs a Mac with Xcode and an Apple developer account.

## Sign the app

1. Open `ios/Runner.xcworkspace` in Xcode.
2. For both the **Runner** and **ResumeWidgetExtension** targets, choose your
   team under Signing & Capabilities.
3. Both targets share the app group `group.com.danopat.audiobooksApp`. If Xcode
   can't register that name, choose another in both targets, and change it in
   `lib/phone/home_widget.dart` and `ios/ResumeWidget/ResumeWidget.swift`.

The widget needs iOS 17. The app itself runs on iOS 15 and newer.

## Turn on CarPlay

The CarPlay code is always built, but the app only appears in a car after Apple
approves it.

1. Ask Apple for the CarPlay **audio** entitlement at
   <https://developer.apple.com/contact/carplay>.
2. Once approved, open the App ID `com.danopat.audiobooksApp` in your developer
   account and turn on the CarPlay audio capability.
3. Create a provisioning profile for that App ID and download it.
4. In Xcode, turn off "Automatically manage signing" for Runner and choose that
   profile.
5. Set Code Signing Entitlements for Runner to
   `Runner/RunnerCarPlay.entitlements`. Before approval, signing with this file
   fails, which is why it is not the default.
6. Run the app on a connected iPhone and open CarPlay Simulator from Xcode's
   Device Hub.

Apple describes the same steps in
[Preparing your iOS app for CarPlay development](https://developer.apple.com/documentation/carplay/preparing-your-ios-app-for-carplay-development).

## How it fits together

CarPlay and the widget can start the app without its screens, so
`AppDelegate.swift` starts the Flutter engine with the app.
`PhoneBridge.swift` and `lib/phone/phone_bridge.dart` are the two ends of the
channel between them.
