# BeautyAlarm for iPhone

A standalone SwiftUI app: no server, no account, works offline. Data is stored on
the phone with SwiftData, and reminders are local notifications. Requires iOS 17
and Xcode 16 or later.

## Run it on your iPhone

1. Open `ios/BeautyAlarm.xcodeproj` in Xcode.
2. Select the **BeautyAlarm** target, then **Signing & Capabilities**, and choose
   your team. If the bundle identifier `com.pablogtuoc.beautyalarm` is taken,
   change it here.
3. Connect the phone, pick it as the destination, and press Run.

For TestFlight or the App Store: **Product > Archive**, then **Distribute App**.

## Layout

```
BeautyAlarmCore/     rules: due dates, streaks, trackers, reminder planning
BeautyAlarm/         the app: SwiftData models, notifications, screens
BeautyAlarmTests/    storage tests
BeautyAlarmUITests/  drives the app through the daily path
```

## Good to know

* Reminders are planned ahead, up to the 64 iOS allows per app. Opening the app
  extends the window. If it runs out, the last reminder says so.
* It does not share data with the web app, and nothing is imported from it.
* Deleting the app deletes its data. A device backup includes it.
