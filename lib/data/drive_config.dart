import 'dart:io';

/// Google OAuth client ids for Drive sign-in. They identify the app to
/// Google and are public (they ship inside every build), so they live in
/// the source instead of build-time variables. Google accepts a sign-in
/// only from builds whose package and signing certificate (Android) or
/// bundle id (macOS) are registered with these clients.

/// The project's Web application client. Android sign-in names it as the
/// server client; the Android clients themselves need no id in the app.
const driveWebClientId =
    '358382509615-n9i4p1rnla4qkmrder6kke9s6q5lgscv.apps.googleusercontent.com';

/// The iOS-type client registered for bundle id com.wordmark.wordmark,
/// used by the macOS app. Empty until that client exists.
const driveAppleClientId = '';

/// The client this platform signs in with, or empty when Drive is not
/// available here.
String get driveClientId {
  if (Platform.isAndroid) return driveWebClientId;
  if (Platform.isMacOS) return driveAppleClientId;
  return '';
}
