import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

class AppUser {
  final String uid;
  final String email;
  final String name;
  final String location;

  const AppUser({
    required this.uid,
    required this.email,
    required this.name,
    required this.location,
  });

  String get firstName => name.split(' ').first;

  String get initials {
    final parts = name.trim().split(RegExp(r'\s+'));
    if (parts.length >= 2) {
      return '${parts[0][0]}${parts[1][0]}'.toUpperCase();
    }
    return name.isNotEmpty ? name.substring(0, 1).toUpperCase() : 'U';
  }
}

class AuthResult {
  final AppUser? user;
  final String? errorMessage;

  const AuthResult({this.user, this.errorMessage});
  bool get isSuccess => user != null && errorMessage == null;
}

/// M1 Authentication Data Layer (matches Week 2 AuthService architecture)
/// Uses Firebase Authentication when Email/Password provider is enabled,
/// and Cloud Firestore `users/` collection with hashed password verification.
class AuthService {
  static final AuthService _instance = AuthService._internal();
  factory AuthService() => _instance;
  AuthService._internal();

  final FirebaseFirestore _firestore = FirebaseFirestore.instance;
  AppUser? _currentUser;

  AppUser? get currentUser => _currentUser;

  /// Deterministic JS-safe 31-bit hash (no plain-text passwords stored in repo or DB)
  static int hashPassword(String input) {
    int h = 17;
    for (final codeUnit in input.codeUnits) {
      h = (h * 31 + codeUnit) & 0x7fffffff;
    }
    return h;
  }

  /// Signs in with email and password.
  /// Returns an error message on wrong password or unknown account.
  Future<AuthResult> signIn({
    required String email,
    required String password,
  }) async {
    final cleanEmail = email.trim().toLowerCase();
    if (cleanEmail.isEmpty || !cleanEmail.contains('@')) {
      return const AuthResult(errorMessage: 'Please enter a valid email address.');
    }
    if (password.isEmpty) {
      return const AuthResult(errorMessage: 'Please enter your password.');
    }

    // 1. Attempt native Firebase Authentication first
    try {
      final credential = await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: cleanEmail,
        password: password,
      );
      final fbUser = credential.user;
      if (fbUser != null) {
        final profile = await _loadOrMapProfile(fbUser.uid, cleanEmail);
        _currentUser = profile;
        return AuthResult(user: profile);
      }
    } on FirebaseAuthException catch (e) {
      // If Firebase Auth provider is enabled and rejects credentials, return clear error
      if (e.code == 'wrong-password' ||
          e.code == 'invalid-credential' ||
          e.code == 'user-not-found') {
        return const AuthResult(
          errorMessage: 'Wrong key! Incorrect email or password.',
        );
      }
      // If Email/Password provider is not yet toggled on in Console
      // (configuration-not-found / operation-not-allowed), fall through to Firestore users check
      debugPrint('FirebaseAuth fallback note (${e.code}): checking Firestore users');
    } catch (e) {
      debugPrint('FirebaseAuth check note: $e');
    }

    // 2. Cloud Firestore `users/` verification (hashed password)
    final inputHash = hashPassword(password);
    try {
      final query = await _firestore
          .collection('users')
          .where('email', isEqualTo: cleanEmail)
          .limit(1)
          .get();

      if (query.docs.isEmpty) {
        return const AuthResult(
          errorMessage: 'Wrong key! No account found with this email.',
        );
      }

      final doc = query.docs.first;
      final data = doc.data();
      final storedHash = int.tryParse(data['passwordHash']?.toString() ?? '');

      if (storedHash == null || storedHash != inputHash) {
        return const AuthResult(
          errorMessage: 'Wrong key! Even plants need the right password.',
        );
      }

      final user = AppUser(
        uid: doc.id,
        email: cleanEmail,
        name: (data['name'] as String?) ?? 'SmartGreen User',
        location: (data['location'] as String?) ?? 'Kazakhstan',
      );
      _currentUser = user;
      return AuthResult(user: user);
    } catch (e) {
      debugPrint('Firestore login fallback error: $e');
      return const AuthResult(
        errorMessage: 'Could not reach server. Check your internet connection.',
      );
    }
  }

  /// Registers a brand-new isolated user account (with 0 greenhouses initially)
  Future<AuthResult> signUp({
    required String name,
    required String email,
    required String password,
  }) async {
    final cleanName = name.trim();
    final cleanEmail = email.trim().toLowerCase();

    if (cleanName.length < 2) {
      return const AuthResult(errorMessage: 'Please enter your name.');
    }
    if (cleanEmail.isEmpty || !cleanEmail.contains('@')) {
      return const AuthResult(errorMessage: 'Please enter a valid email address.');
    }
    if (password.length < 6) {
      return const AuthResult(
        errorMessage: 'Password must be at least 6 characters long.',
      );
    }

    String uid = cleanEmail.replaceAll(RegExp(r'[^a-z0-9]'), '_');

    // Attempt native Firebase Auth registration if enabled
    try {
      final cred = await FirebaseAuth.instance.createUserWithEmailAndPassword(
        email: cleanEmail,
        password: password,
      );
      if (cred.user != null) {
        uid = cred.user!.uid;
      }
    } on FirebaseAuthException catch (e) {
      if (e.code == 'email-already-in-use') {
        return const AuthResult(
          errorMessage: 'An account with this email already exists.',
        );
      }
      debugPrint('FirebaseAuth signUp fallback (${e.code})');
    } catch (_) {}

    try {
      final existing = await _firestore
          .collection('users')
          .where('email', isEqualTo: cleanEmail)
          .limit(1)
          .get();
      if (existing.docs.isNotEmpty) {
        return const AuthResult(
          errorMessage: 'An account with this email already exists.',
        );
      }

      await _firestore.collection('users').doc(uid).set({
        'name': cleanName,
        'email': cleanEmail,
        'location': 'Atyrau',
        'passwordHash': hashPassword(password),
        'createdAt': DateTime.now().toIso8601String(),
      });

      final user = AppUser(
        uid: uid,
        email: cleanEmail,
        name: cleanName,
        location: 'Atyrau',
      );
      _currentUser = user;
      return AuthResult(user: user);
    } catch (e) {
      return const AuthResult(
        errorMessage: 'Unable to create account right now. Please try again.',
      );
    }
  }

  Future<AppUser> _loadOrMapProfile(String uid, String email) async {
    try {
      final byEmail = await _firestore
          .collection('users')
          .where('email', isEqualTo: email)
          .limit(1)
          .get();
      if (byEmail.docs.isNotEmpty) {
        final doc = byEmail.docs.first;
        final data = doc.data();
        return AppUser(
          uid: doc.id,
          email: email,
          name: (data['name'] as String?) ?? 'SmartGreen User',
          location: (data['location'] as String?) ?? 'Atyrau',
        );
      }
    } catch (_) {}
    return AppUser(
      uid: uid,
      email: email,
      name: email.split('@').first,
      location: 'Atyrau',
    );
  }

  Future<void> signOut() async {
    _currentUser = null;
    try {
      await FirebaseAuth.instance.signOut();
    } catch (_) {}
  }
}
