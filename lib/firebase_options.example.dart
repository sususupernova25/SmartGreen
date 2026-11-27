import 'package:firebase_core/firebase_core.dart';

/// Template for Firebase configuration (safe to commit to GitHub).
/// Copy this file to `lib/firebase_options.dart` and replace placeholders
/// with your Firebase project values from the Firebase Console.
/// Note: `lib/firebase_options.dart` is listed in `.gitignore` to keep keys off GitHub.
class DefaultFirebaseOptions {
  static const FirebaseOptions web = FirebaseOptions(
    apiKey: "YOUR_FIREBASE_API_KEY",
    appId: "YOUR_FIREBASE_APP_ID",
    messagingSenderId: "YOUR_MESSAGING_SENDER_ID",
    projectId: "smartgreen-b9cbe",
    storageBucket: "smartgreen-b9cbe.firebasestorage.app",
  );
}
