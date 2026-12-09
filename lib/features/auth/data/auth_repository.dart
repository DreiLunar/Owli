import 'dart:async';

import 'package:flutter/foundation.dart' show Listenable, ValueNotifier, kIsWeb;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

class _CachedDisplayName {
  const _CachedDisplayName({required this.uid, required this.name});

  final String uid;
  final String name;
}

class AuthRepository {
  final _auth = FirebaseAuth.instance;
  final _db = FirebaseFirestore.instance;

  static final ValueNotifier<_CachedDisplayName?> _liveDisplayName =
      ValueNotifier<_CachedDisplayName?>(null);

  static Listenable get displayNameListenable => _liveDisplayName;

  static String? cachedDisplayNameFor(String? uid) {
    final _CachedDisplayName? cached = _liveDisplayName.value;
    if (uid == null || cached == null || cached.uid != uid) return null;
    return cached.name;
  }

  Stream<User?> authChanges() => _auth.idTokenChanges();
  User? get currentUser => _auth.currentUser;

  Stream<String?> displayNameChanges() {
    final user = currentUser;
    if (user == null) return Stream<String?>.value(null);
    final String uid = user.uid;

    late final StreamController<String?> controller;
    StreamSubscription<User?>? authSub;
    StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? docSub;
    User? latestUser = user;
    String? latestFirestoreName;
    String? lastEmitted;
    bool hasEmitted = false;

    String? resolveName() {
      final User? activeUser = latestUser;
      if (activeUser == null || activeUser.uid != uid) return null;

      final String? cached = cachedDisplayNameFor(uid);
      if (cached != null && cached.isNotEmpty) return cached;

      final String? authName = activeUser.displayName?.trim();
      if (authName != null && authName.isNotEmpty) return authName;

      final String? stored = latestFirestoreName?.trim();
      if (stored != null && stored.isNotEmpty) return stored;

      final String? email = activeUser.email?.trim();
      if (email != null && email.isNotEmpty) {
        return email.split('@').first;
      }
      return null;
    }

    void emitCurrent() {
      if (controller.isClosed) return;
      final String? next = resolveName();
      if (!hasEmitted || next != lastEmitted) {
        hasEmitted = true;
        lastEmitted = next;
        controller.add(next);
      }
    }

    void onCachedChange() => emitCurrent();

    controller = StreamController<String?>(
      onListen: () {
        emitCurrent();
        _liveDisplayName.addListener(onCachedChange);
        authSub = _auth.userChanges().listen((User? updatedUser) {
          latestUser = updatedUser;
          emitCurrent();
        });
        docSub = _db
            .collection('users')
            .doc(uid)
            .snapshots()
            .listen(
              (DocumentSnapshot<Map<String, dynamic>> snapshot) {
                final dynamic raw = snapshot.data()?['name'];
                latestFirestoreName = raw is String ? raw.trim() : null;
                emitCurrent();
              },
              onError: (_) {
                emitCurrent();
              },
            );
      },
      onCancel: () async {
        _liveDisplayName.removeListener(onCachedChange);
        await authSub?.cancel();
        await docSub?.cancel();
      },
    );

    return controller.stream;
  }

  Future<void> updateDisplayName(String name) async {
    final user = currentUser;
    if (user == null) throw StateError('Authentication required.');
    final cleanName = name.trim();
    if (cleanName.isEmpty) throw ArgumentError('Name cannot be empty.');

    await user.updateDisplayName(cleanName);
    await user.reload();
    _liveDisplayName.value = _CachedDisplayName(uid: user.uid, name: cleanName);
    await _db.collection('users').doc(user.uid).set({
      'name': cleanName,
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  Future<void> signUp(String name, String email, String password) async {
    final UserCredential credential = await _auth
        .createUserWithEmailAndPassword(
          email: email.trim(),
          password: password,
        );
    final User user = credential.user!;
    final String cleanName = name.trim();
    await user.updateDisplayName(cleanName);
    await user.reload();
    _liveDisplayName.value = _CachedDisplayName(uid: user.uid, name: cleanName);
    await user.sendEmailVerification();
  }

  Future<void> signIn(String email, String password) async {
    await _auth.signInWithEmailAndPassword(
      email: email.trim(),
      password: password,
    );
  }

  Future<void> resendVerificationEmail() async {
    final User? user = currentUser;
    if (user == null) throw StateError('Authentication required.');
    if (!user.emailVerified) await user.sendEmailVerification();
  }

  Future<bool> refreshEmailVerification() async {
    final User? user = currentUser;
    if (user == null) return false;

    await user.reload();
    final User? refreshedUser = currentUser;
    if (refreshedUser == null || !refreshedUser.emailVerified) return false;

    // Refresh the ID token so Firestore rules and callable functions receive
    // the updated email_verified claim immediately.
    await refreshedUser.getIdToken(true);

    final DocumentReference<Map<String, dynamic>> profileRef = _db
        .collection('users')
        .doc(refreshedUser.uid);
    final DocumentSnapshot<Map<String, dynamic>> profile = await profileRef
        .get();
    final Map<String, Object?> profileData = <String, Object?>{
      'name': refreshedUser.displayName?.trim() ?? '',
      'email': refreshedUser.email ?? '',
      'emailVerified': true,
      'updatedAt': FieldValue.serverTimestamp(),
    };
    if (!profile.exists) {
      profileData['createdAt'] = FieldValue.serverTimestamp();
    }
    await profileRef.set(profileData, SetOptions(merge: true));
    return true;
  }

  Future<void> deleteAccount({
    String? password,
    required String providerId,
  }) async {
    final User? user = currentUser;
    if (user == null) {
      throw StateError('Sign in again before deleting this account.');
    }
    final Set<String> providerIds = user.providerData
        .map((UserInfo provider) => provider.providerId)
        .toSet();
    if (!providerIds.contains(providerId)) {
      throw StateError(
        'That sign-in provider is no longer linked to this account.',
      );
    }

    if (providerId == 'password') {
      final String? email = user.email;
      if (email == null ||
          email.isEmpty ||
          password == null ||
          password.isEmpty) {
        throw StateError('Enter your password to confirm account deletion.');
      }
      await user.reauthenticateWithCredential(
        EmailAuthProvider.credential(email: email, password: password),
      );
    } else if (!<String>{
      'phone',
      'firebase',
      'anonymous',
    }.contains(providerId)) {
      final OAuthProvider provider = OAuthProvider(providerId);
      if (kIsWeb) {
        await user.reauthenticateWithPopup(provider);
      } else {
        await user.reauthenticateWithProvider(provider);
      }
    } else {
      throw StateError(
        'This provider does not support in-app reauthentication yet. Sign out and use a supported linked provider, then retry.',
      );
    }
    if (_auth.currentUser?.uid != user.uid) {
      throw StateError('Authentication changed during account deletion.');
    }

    final String uid = user.uid;
    final CollectionReference<Map<String, dynamic>> notes = _db.collection(
      'notes',
    );
    await _deleteOwnedDocuments(notes.where('ownerId', isEqualTo: uid));

    await _deleteOwnedDocuments(
      _db.collection('progress').where('userId', isEqualTo: uid),
    );

    final QuerySnapshot<Map<String, dynamic>> deckSnapshot = await _db
        .collection('decks')
        .where('ownerId', isEqualTo: uid)
        .get(const GetOptions(source: Source.server));
    for (final QueryDocumentSnapshot<Map<String, dynamic>> deck
        in deckSnapshot.docs) {
      if (deck.data()['deleting'] != true) {
        await deck.reference.update(<String, Object?>{
          'deleting': true,
          'updatedAt': FieldValue.serverTimestamp(),
        });
      }
      final CollectionReference<Map<String, dynamic>> cards = deck.reference
          .collection('cards');
      await _deleteOwnedDocuments(cards);
      await deck.reference.delete();
    }

    final QuerySnapshot<Map<String, dynamic>> shares = await _db
        .collection('sharedDecks')
        .where('ownerId', isEqualTo: uid)
        .get(const GetOptions(source: Source.server));
    for (final QueryDocumentSnapshot<Map<String, dynamic>> share
        in shares.docs) {
      await _deleteOwnedDocuments(share.reference.collection('cards'));
      await share.reference.delete();
    }

    final QuerySnapshot<Map<String, dynamic>> groups = await _db
        .collection('studyGroups')
        .where('memberIds', arrayContains: uid)
        .get(const GetOptions(source: Source.server));
    for (final QueryDocumentSnapshot<Map<String, dynamic>> group
        in groups.docs) {
      if (group.data()['ownerId'] == uid) {
        await _deleteOwnedDocuments(group.reference.collection('tasks'));
        await _deleteOwnedDocuments(group.reference.collection('members'));
        await group.reference.delete();
      } else {
        final WriteBatch leaveBatch = _db.batch();
        leaveBatch.update(group.reference, <String, Object?>{
          'memberIds': FieldValue.arrayRemove(<String>[uid]),
          'updatedAt': FieldValue.serverTimestamp(),
        });
        leaveBatch.delete(group.reference.collection('members').doc(uid));
        await leaveBatch.commit();
      }
    }

    await _deleteOwnedDocuments(
      _db.collection('subjects').where('ownerId', isEqualTo: uid),
    );
    await _deleteOwnedDocuments(
      _db.collection('users').doc(uid).collection('studyDays'),
    );
    await _deleteOwnedDocuments(
      _db.collection('users').doc(uid).collection('studySettings'),
    );
    await _db.collection('users').doc(uid).delete();

    if (_auth.currentUser?.uid != uid) {
      throw StateError('Authentication changed during account deletion.');
    }
    await user.delete();
  }

  Future<void> _deleteOwnedDocuments(Query<Map<String, dynamic>> query) async {
    while (true) {
      final QuerySnapshot<Map<String, dynamic>> page = await query
          .limit(400)
          .get(const GetOptions(source: Source.server));
      if (page.docs.isEmpty) return;

      final WriteBatch batch = _db.batch();
      for (final QueryDocumentSnapshot<Map<String, dynamic>> document
          in page.docs) {
        batch.delete(document.reference);
      }
      await batch.commit();
      if (page.docs.length < 400) return;
    }
  }

  Future<void> signOut() => _auth.signOut();
}

String authErrorMessage(Object e) {
  if (e is FirebaseAuthException) {
    switch (e.code) {
      case 'invalid-email':
        return 'That email address is not valid.';
      case 'user-not-found':
      case 'wrong-password':
      case 'invalid-credential':
        return 'Incorrect email or password.';
      case 'email-already-in-use':
        return 'An account with this email already exists.';
      case 'weak-password':
        return 'Password must be at least 6 characters.';
      case 'network-request-failed':
        return 'No internet connection. Try again.';
      case 'too-many-requests':
        return 'Too many attempts. Please wait and try again.';
    }
  }
  return 'Something went wrong. Please try again.';
}
