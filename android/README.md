# kinomy for Android

kinomy is a dark-mode Jetpack Compose app for the Project 1 family economy. It uses the same Express API and Postgres ledger as the iPhone and web apps.

## Build and run

Install Android Studio, Android SDK Platform 37.1 and JDK 21. Open `android/` in Android Studio or run:

```sh
cd android
./gradlew assembleDebug
```

The APK is at `app/build/outputs/apk/debug/app-debug.apk`. The app supports Android 8.0 (API 26) and later. In `local.properties`, set `CLERK_PUBLISHABLE_KEY` to the key for the Clerk instance configured on your API. You can also set the same Gradle property in your user Gradle properties or through `ORG_GRADLE_PROJECT_CLERK_PUBLISHABLE_KEY`. Keep local configuration out of Git.

Debug builds reach the host API at `http://10.0.2.2:8787` from the Android emulator. Follow the [repository README](../README.md) to start the database, run migrations, and start Express. Use the same Clerk development instance for the app and local API. Release builds use `https://api.kinomy.jiayangchen.com` and the production Clerk instance.

## Clerk and Google sign-in

1. Enable the Native API in the Clerk Dashboard for each instance. Enable the password, email, username, and Google sign-in methods used by your deployment. Managed kid accounts rely on backend-created Clerk users and one-time sign-in tickets.
2. Run `./gradlew signingReport` to get the fingerprints for your debug build. For a production keystore, use `keytool -list -v -keystore /path/to/release.keystore`. If you distribute through Google Play with Play App Signing, use the app-signing certificate for the installed Play build.
3. In Clerk's Native applications settings, register `com.jiayangchen.kinomy` with the **SHA-256** fingerprint of each certificate whose builds use that instance.
4. In Google Cloud, create an Android OAuth client for the package and the certificate's **SHA-1** fingerprint. Create a Web OAuth client with the callback URI Clerk shows for the Google connection. In the Clerk Dashboard, enable Google and enter that Web client's credentials. Repeat for production with the release certificate and production callback.

[Clerk Android quickstart](https://clerk.com/docs/android/getting-started/quickstart) · [Clerk native Google setup](https://clerk.com/docs/android/guides/configure/auth-strategies/sign-in-with-google)

## QR and App Links

Parent-generated QR codes use `kinomy://join?token=…` and `kinomy://kid-login?code=…`. The scanner and pasted-code flows also accept the corresponding HTTPS links. For Android to open HTTPS links directly from other apps, serve a Digital Asset Links statement from the public link host at `/.well-known/assetlinks.json`. Associate `com.jiayangchen.kinomy` and its installed signing certificate's SHA-256 fingerprint with `delegate_permission/common.handle_all_urls`.

## Firebase Cloud Messaging

Register `com.jiayangchen.kinomy` in your Firebase project and place its `google-services.json` in `android/app/`. Rebuild the app. Use a Google Play emulator image or a compatible physical device for FCM. Without that file, the app still builds and in-app alerts still work. The server's Android push sender is currently a stub. [Firebase Android setup](https://firebase.google.com/docs/android/setup)

## Screen layout

Kotlin sources live in `app/src/main/java/com/jiayangchen/kinomy/`.

| Feature | Source |
| --- | --- |
| App entry, tabs and onboarding | `MainActivity.kt`, `Onboarding.kt` |
| Custom sign-in, sign-up, Google and kid sign-in | `AuthScreen.kt`, `AuthFlow.kt` |
| QR scanner, QR display and code parsing | `QrCodes.kt` |
| Family selection, pending invites and activity paging | `AppModel.kt` |
| Home, payments, requests, receipts and savings | `WalletScreen.kt` |
| Clerk account details and password change | `AccountScreen.kt` |
| PIN keypad and biometric vault | `PinCoordinator.kt` |
| Chore lists, creation, submissions, review and archive | `ChoresScreen.kt` |
| Profile, family settings, PIN changes, kids, allowances and QR codes | `MeScreen.kt` |
| Alerts and read status | `AlertsScreen.kt` |
| Network client, wire models and realtime | `ApiClient.kt`, `Models.kt`, `Realtime.kt` |
| Clerk initialization and optional FCM registration | `KinomyApplication.kt` |
| Cobalt theme and type | `Theme.kt` |
| Shared settings and chore form components | `FeatureUi.kt` |
| Kid shop and orders | `ShopScreen.kt` |
| Pay codes | `PayCodeScreen.kt` |
| Parent store, items and sales | `ParentStoreScreen.kt`, `ItemEditor.kt` |
| NFC cards | `CardsSection.kt`, `NfcReader.kt` |
| Register | `RegisterScreen.kt` |
| Shared store UI | `StoreShared.kt` |

NFC is optional. The register shows "Tap a card" only on a phone with an NFC reader, and only when the family has at least one card. If NFC is turned off, the app shows a button that opens the NFC settings.
