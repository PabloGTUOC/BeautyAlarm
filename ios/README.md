# BeautyAlarm for iPhone and Apple Watch

A standalone SwiftUI app: no server to run, no sign-up, works offline. Data is
stored on the phone with SwiftData and synced to your private iCloud. Reminders are local notifications. Requires iOS 17,
watchOS 10 for the watch app, and Xcode 16 or later.

## Run it on your iPhone

1. Open `ios/BeautyAlarm.xcodeproj` in Xcode.
2. Under **Signing & Capabilities**, choose your team for both the **BeautyAlarm**
   and **BeautyAlarmWatch** targets. If the bundle identifier is taken, change
   `APP_BUNDLE_ID` in the project's **Build Settings**; both apps follow it.
   If the iCloud container shows in red, press the refresh button beneath it.
3. Connect the phone, pick it as the destination, and press Run.
4. The watch app comes with it. If it does not appear by itself, install it from
   the Watch app on the iPhone, then open BeautyAlarm on the phone once.

For TestFlight or the App Store: **Product > Archive**, then **Distribute App**.

**Before the first TestFlight or App Store build, and after any change to the
stored fields,** set up iCloud's production database, or those builds will not sync:

1. In Xcode, **Product > Scheme > Edit Scheme > Run > Arguments**, add
   `-initCloudSchema`, run once on a phone signed in to iCloud, and wait for
   "CloudKit schema initialized" in the console. Then remove the argument.
2. In the [CloudKit Console](https://icloud.developer.apple.com), open the
   container and choose **Deploy Schema Changes**.

## Layout

```
BeautyAlarmCore/     rules: due dates, streaks, trackers, reminder planning
BeautyAlarm/         the app: SwiftData models, notifications, screens
BeautyAlarmWatch/    the watch app: Today, tap to finish, swipe to skip
BeautyAlarmTests/    storage tests
BeautyAlarmUITests/  drives the app through the daily path
```

## Good to know

* Reminders are planned ahead, up to the 64 iOS allows per app. Opening the app
  extends the window. If it runs out, the last reminder says so.
* Reminders reach the watch by iOS forwarding them when the phone is locked.
* To bring your web data over: **Settings > Export my data** in the web app, get the
  file onto the phone, then **Settings > Import from the web app** here. Importing
  a newer export later adds only what is missing. There is no ongoing sync.
* Settings shows when iCloud last synced. Reinstalling brings the data back.
* Apps run from Xcode and apps from TestFlight or the App Store use separate iCloud
  databases, so data does not move between them.
