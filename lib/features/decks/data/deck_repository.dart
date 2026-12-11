import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';

import '../../flashcards/data/mappers/firestore_study_mapper.dart';
import '../../flashcards/domain/models/deck.dart';
import '../../flashcards/domain/models/flashcard.dart';
import '../../flashcards/data/mappers/study_progress_key.dart';
import '../../flashcards/domain/models/study_progress.dart';
import '../../flashcards/domain/models/study_goal.dart';
import '../../flashcards/domain/models/study_streak.dart';
import '../../flashcards/domain/models/study_insights.dart';
import '../../flashcards/domain/models/imported_flashcard.dart';
import '../../flashcards/domain/services/spaced_repetition_scheduler.dart';

class DeckRepository {
  final FirebaseFirestore _db;
  final FirebaseAuth _auth;
  final String? _scopedUserId;

  DeckRepository({
    FirebaseFirestore? firestore,
    FirebaseAuth? auth,
    String? scopedUserId,
  }) : _db = firestore ?? FirebaseFirestore.instance,
       _auth = auth ?? FirebaseAuth.instance,
       _scopedUserId = scopedUserId?.trim();

  static const _serverOnly = GetOptions(source: Source.server);
  static const maxSessionResults = 10;

  String get _uid {
    final user = _auth.currentUser;

    if (user == null) {
      throw StateError('Authentication required.');
    }

    if (_scopedUserId != null && user.uid != _scopedUserId) {
      throw StateError('Repository belongs to a different user.');
    }

    return user.uid;
  }

  void _requireSameUser(String uid) {
    if (_auth.currentUser?.uid != uid) {
      throw StateError('Authentication changed during the operation.');
    }
  }

  Future<void> _refreshVerifiedSession(String uid) async {
    final User? user = _auth.currentUser;
    if (user == null || user.uid != uid) {
      throw StateError('Authentication required. Sign in again and retry.');
    }

    await user.reload();
    final User? refreshedUser = _auth.currentUser;
    if (refreshedUser == null || refreshedUser.uid != uid) {
      throw StateError('Authentication changed. Sign in again and retry.');
    }
    if (!refreshedUser.emailVerified) {
      throw StateError(
        'Firebase Auth currently reports this email as unverified. '
        'Refresh the verification screen and try again.',
      );
    }

    final IdTokenResult token = await refreshedUser.getIdTokenResult(true);
    if (token.claims?['email_verified'] != true) {
      throw StateError(
        'Firebase Auth confirms the email, but the refreshed ID token '
        'does not contain the verified claim yet. Sign out and back in, '
        'then retry.',
      );
    }
    _requireSameUser(uid);
  }

  String _requiredText(String value, String field) {
    final clean = value.trim();

    if (clean.isEmpty) {
      throw ArgumentError('$field cannot be empty.');
    }

    return clean;
  }

  String _documentId(String id) {
    if (id.trim().isEmpty || id.contains('/') || id == '.' || id == '..') {
      throw ArgumentError('Invalid document ID.');
    }

    return id;
  }

  DocumentReference<Map<String, dynamic>> _deckRef(String deckId) {
    return _db.collection('decks').doc(_documentId(deckId));
  }

  Future<QuerySnapshot<Map<String, dynamic>>> _getQuery(
    Query<Map<String, dynamic>> query,
  ) async {
    try {
      return await query.get(_serverOnly);
    } on FirebaseException catch (error) {
      if (error.code == 'unavailable' || error.code == 'deadline-exceeded') {
        return query.get(const GetOptions(source: Source.cache));
      }
      rethrow;
    }
  }

  Future<DocumentSnapshot<Map<String, dynamic>>> _getDoc(
    DocumentReference<Map<String, dynamic>> ref,
  ) async {
    try {
      return await ref.get(_serverOnly);
    } on FirebaseException catch (error) {
      if (error.code == 'unavailable' || error.code == 'deadline-exceeded') {
        return ref.get(const GetOptions(source: Source.cache));
      }
      rethrow;
    }
  }

  Future<DocumentReference<Map<String, dynamic>>> _requireOwnedDeck(
    String deckId,
    String uid,
  ) async {
    _requireSameUser(uid);

    final ref = _deckRef(deckId);
    final snapshot = await _getDoc(ref);

    _requireSameUser(uid);

    if (!snapshot.exists || snapshot.data()?['ownerId'] != uid) {
      throw StateError('Deck not found or access denied.');
    }

    return ref;
  }

  Query<Map<String, dynamic>> _progressQuery({
    required String uid,
    required String deckId,
  }) {
    return _db
        .collection('progress')
        .where('userId', isEqualTo: uid)
        .where('deckId', isEqualTo: deckId);
  }

  DocumentReference<Map<String, dynamic>> _progressRef({
    required String uid,
    required String deckId,
    required String cardId,
  }) {
    final id = StudyProgressKey.build(
      userId: uid,
      deckId: deckId,
      cardId: cardId,
    );

    return _db.collection('progress').doc(id);
  }

  String _studyDayKey(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}'
      '${date.month.toString().padLeft(2, '0')}'
      '${date.day.toString().padLeft(2, '0')}';

  CollectionReference<Map<String, dynamic>> _studyDays(String uid) =>
      _db.collection('users').doc(uid).collection('studyDays');

  DocumentReference<Map<String, dynamic>> _studyGoalRef(String uid) => _db
      .collection('users')
      .doc(uid)
      .collection('studySettings')
      .doc('weeklyGoal');

  Future<void> createDeck({
    required String subjectId,
    required String title,
    String description = '',
  }) async {
    final uid = _uid;
    final cleanSubject = _requiredText(subjectId, 'Subject ID');
    final cleanTitle = _requiredText(title, 'Title');

    await _db.collection('decks').add({
      'ownerId': uid,
      'subjectId': cleanSubject,
      'title': cleanTitle,
      'description': description.trim(),
      'createdAt': FieldValue.serverTimestamp(),
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  Future<String> createDeckFromImport({
    required String subjectId,
    required String title,
    required List<ImportedFlashcard> cards,
  }) async {
    if (cards.isEmpty || cards.length > 450) {
      throw ArgumentError('Import between 1 and 450 flashcards at a time.');
    }
    final String uid = _uid;
    final String cleanSubject = _requiredText(subjectId, 'Subject ID');
    final String cleanTitle = _requiredText(title, 'Title');
    final List<ImportedFlashcard> cleanCards = cards
        .map((ImportedFlashcard card) {
          return ImportedFlashcard(
            front: _requiredText(card.front, 'Question'),
            back: _requiredText(card.back, 'Answer'),
          );
        })
        .toList(growable: false);

    final DocumentReference<Map<String, dynamic>> deckRef = _db
        .collection('decks')
        .doc();
    _requireSameUser(uid);
    await deckRef.set(<String, dynamic>{
      'ownerId': uid,
      'subjectId': cleanSubject,
      'title': cleanTitle,
      'description': 'Imported from CSV',
      'createdAt': FieldValue.serverTimestamp(),
      'updatedAt': FieldValue.serverTimestamp(),
    });
    _requireSameUser(uid);

    final WriteBatch batch = _db.batch();
    final CollectionReference<Map<String, dynamic>> cardsRef = deckRef
        .collection('cards');
    for (final ImportedFlashcard card in cleanCards) {
      batch.set(cardsRef.doc(), <String, dynamic>{
        'deckId': deckRef.id,
        'front': card.front,
        'back': card.back,
        'sourceNoteId': null,
        'createdAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      });
    }
    try {
      await batch.commit();
      _requireSameUser(uid);
      return deckRef.id;
    } catch (_) {
      try {
        await deleteDeck(deckRef.id);
      } catch (_) {
        // Preserve the original failure if cleanup is also unavailable.
      }
      rethrow;
    }
  }

  Stream<QuerySnapshot<Map<String, dynamic>>> watchMyDecks() {
    return _db
        .collection('decks')
        .where('ownerId', isEqualTo: _uid)
        .snapshots();
  }

  Stream<QuerySnapshot<Map<String, dynamic>>> watchMyProgress() {
    return _db
        .collection('progress')
        .where('userId', isEqualTo: _uid)
        .snapshots();
  }

  Stream<QuerySnapshot<Map<String, dynamic>>> watchMyStudyDays() {
    return _studyDays(_uid).where('userId', isEqualTo: _uid).snapshots();
  }

  Future<List<Deck>> fetchDecks() async {
    final uid = _uid;

    final snapshot = await _getQuery(
      _db.collection('decks').where('ownerId', isEqualTo: uid),
    );

    _requireSameUser(uid);

    final decks = snapshot.docs.map((document) {
      if (!snapshot.metadata.isFromCache &&
          document.metadata.hasPendingWrites) {
        throw StateError('Deck changes are awaiting confirmation.');
      }

      final deck = FirestoreStudyMapper.deckFromMap(
        id: document.id,
        data: document.data(),
      );

      if (deck.ownerId != uid) {
        throw StateError('Unexpected deck owner.');
      }

      return deck;
    }).toList();

    decks.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

    return List<Deck>.unmodifiable(decks);
  }

  Future<void> updateDeck({
    required String deckId,
    required String title,
    String description = '',
  }) async {
    final uid = _uid;
    final cleanTitle = _requiredText(title, 'Title');

    final ref = await _requireOwnedDeck(deckId, uid);

    _requireSameUser(uid);

    await ref.update({
      'title': cleanTitle,
      'description': description.trim(),
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  Future<void> archiveDeck({
    required String deckId,
    required bool archived,
  }) async {
    final String uid = _uid;
    final DocumentReference<Map<String, dynamic>> ref = await _requireOwnedDeck(
      deckId,
      uid,
    );
    _requireSameUser(uid);
    await ref.update(<String, Object?>{
      'isArchived': archived,
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  Future<DateTime> moveDeckToTrash(String deckId) async {
    final String uid = _uid;
    final DocumentReference<Map<String, dynamic>> ref = await _requireOwnedDeck(
      deckId,
      uid,
    );
    _requireSameUser(uid);
    final DateTime purgeAt = DateTime.now().toUtc().add(
      const Duration(days: 30),
    );
    await ref.update(<String, Object?>{
      'isArchived': false,
      'deletedAt': FieldValue.serverTimestamp(),
      'purgeAt': Timestamp.fromDate(purgeAt),
      'updatedAt': FieldValue.serverTimestamp(),
    });
    return purgeAt;
  }

  Future<void> restoreDeck(String deckId) async {
    final String uid = _uid;
    final DocumentReference<Map<String, dynamic>> ref = await _requireOwnedDeck(
      deckId,
      uid,
    );
    _requireSameUser(uid);
    await ref.update(<String, Object?>{
      'isArchived': false,
      'deletedAt': null,
      'purgeAt': null,
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  Future<void> purgeExpiredDeckTrash() async {
    final DateTime now = DateTime.now().toUtc();
    final List<Deck> expired = (await fetchDecks())
        .where(
          (Deck deck) => deck.purgeAt != null && !deck.purgeAt!.isAfter(now),
        )
        .toList(growable: false);
    for (final Deck deck in expired) {
      await deleteDeck(deck.id);
    }
  }

  Future<String> createDeckShare(String deckId) async {
    final String uid = _uid;
    final DocumentReference<Map<String, dynamic>> deckRef =
        await _requireOwnedDeck(deckId, uid);
    final DocumentSnapshot<Map<String, dynamic>> deckSnapshot = await deckRef
        .get(_serverOnly);
    _requireSameUser(uid);
    final Map<String, dynamic> deckData = deckSnapshot.data()!;
    if (deckData['deleting'] == true ||
        deckData['deletedAt'] != null ||
        deckData['isArchived'] == true) {
      throw StateError('Restore this deck before sharing it.');
    }

    final QuerySnapshot<Map<String, dynamic>> cardSnapshot = await deckRef
        .collection('cards')
        .get(_serverOnly);
    _requireSameUser(uid);
    if (cardSnapshot.docs.isEmpty || cardSnapshot.docs.length > 450) {
      throw StateError('Only decks with 1 to 450 cards can be shared.');
    }

    const String alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final Random random = Random.secure();
    for (int attempt = 0; attempt < 5; attempt++) {
      final String code = List<String>.generate(
        8,
        (_) => alphabet[random.nextInt(alphabet.length)],
        growable: false,
      ).join();
      final DocumentReference<Map<String, dynamic>> shareRef = _db
          .collection('sharedDecks')
          .doc(code);
      if ((await shareRef.get(_serverOnly)).exists) continue;

      final WriteBatch batch = _db.batch();
      batch.set(shareRef, <String, Object?>{
        'ownerId': uid,
        'title': deckData['title'],
        'description': deckData['description'] ?? '',
        'cardCount': cardSnapshot.docs.length,
        'createdAt': FieldValue.serverTimestamp(),
      });
      for (int index = 0; index < cardSnapshot.docs.length; index++) {
        final Map<String, dynamic> card = cardSnapshot.docs[index].data();
        batch.set(
          shareRef.collection('cards').doc(index.toString().padLeft(3, '0')),
          <String, Object?>{
            'front': card['front'],
            'back': card['back'],
            'position': index,
          },
        );
      }
      await batch.commit();
      _requireSameUser(uid);
      return code;
    }
    throw StateError('Could not create a unique share code. Try again.');
  }

  Future<String> importSharedDeck({
    required String code,
    required String subjectId,
  }) async {
    final String uid = _uid;
    final String cleanCode = code.trim().toUpperCase();
    if (!RegExp(r'^[A-HJ-NP-Z2-9]{8}$').hasMatch(cleanCode)) {
      throw const FormatException('Enter a valid 8-character share code.');
    }
    final DocumentReference<Map<String, dynamic>> shareRef = _db
        .collection('sharedDecks')
        .doc(cleanCode);
    final DocumentSnapshot<Map<String, dynamic>> share = await shareRef.get(
      _serverOnly,
    );
    _requireSameUser(uid);
    if (!share.exists) {
      throw StateError('No shared deck was found for that code.');
    }
    final Map<String, dynamic> shareData = share.data()!;
    final QuerySnapshot<Map<String, dynamic>> cardSnapshot = await shareRef
        .collection('cards')
        .orderBy('position')
        .limit(450)
        .get(_serverOnly);
    _requireSameUser(uid);
    if (cardSnapshot.docs.isEmpty ||
        cardSnapshot.docs.length != shareData['cardCount']) {
      throw StateError('This shared deck is incomplete or unavailable.');
    }
    final List<ImportedFlashcard> cards = cardSnapshot.docs
        .map((document) {
          final Map<String, dynamic> data = document.data();
          final Object? front = data['front'];
          final Object? back = data['back'];
          if (front is! String || back is! String) {
            throw const FormatException(
              'This shared deck has an invalid card.',
            );
          }
          return ImportedFlashcard(front: front, back: back);
        })
        .toList(growable: false);
    return createDeckFromImport(
      subjectId: subjectId,
      title: shareData['title'] as String? ?? 'Shared deck',
      cards: cards,
    );
  }

  Future<void> deleteDeck(String deckId) async {
    final uid = _uid;
    final deckRef = _deckRef(deckId);

    // Prevent further card and progress writes.
    await _db.runTransaction<void>((transaction) async {
      _requireSameUser(uid);

      final snapshot = await transaction.get(deckRef);

      _requireSameUser(uid);

      if (!snapshot.exists || snapshot.data()?['ownerId'] != uid) {
        throw StateError('Deck not found or access denied.');
      }

      if (snapshot.data()?['deleting'] != true) {
        transaction.update(deckRef, {
          'deleting': true,
          'updatedAt': FieldValue.serverTimestamp(),
        });
      }
    });

    // Remove progress in small batches.
    while (true) {
      _requireSameUser(uid);

      final progress = await _progressQuery(
        uid: uid,
        deckId: deckId,
      ).limit(10).get(_serverOnly);

      _requireSameUser(uid);

      if (progress.docs.isEmpty) break;

      final batch = _db.batch();

      for (final document in progress.docs) {
        batch.delete(document.reference);
      }

      await batch.commit();
    }

    // Remove nested flashcards.
    while (true) {
      _requireSameUser(uid);

      final cards = await deckRef
          .collection('cards')
          .limit(10)
          .get(_serverOnly);

      _requireSameUser(uid);

      if (cards.docs.isEmpty) break;

      final batch = _db.batch();

      for (final document in cards.docs) {
        batch.delete(document.reference);
      }

      await batch.commit();
    }

    _requireSameUser(uid);

    // Delete the parent only after cleanup.
    await deckRef.delete();
  }

  Future<List<Flashcard>> fetchFlashcards({required String deckId}) async {
    final uid = _uid;

    final deckRef = await _requireOwnedDeck(deckId, uid);

    _requireSameUser(uid);

    final snapshot = await _getQuery(deckRef.collection('cards'));

    _requireSameUser(uid);

    final cards = snapshot.docs.map((document) {
      if (!snapshot.metadata.isFromCache &&
          document.metadata.hasPendingWrites) {
        throw StateError('Flashcard changes are awaiting confirmation.');
      }

      return FirestoreStudyMapper.flashcardFromMap(
        id: document.id,
        deckId: deckId,
        data: document.data(),
      );
    }).toList();

    cards.sort((a, b) {
      final byDate = a.createdAt.compareTo(b.createdAt);

      return byDate != 0 ? byDate : a.id.compareTo(b.id);
    });

    return List<Flashcard>.unmodifiable(cards);
  }

  Future<void> createFlashcard({
    required String deckId,
    required String front,
    required String back,
  }) async {
    final uid = _uid;
    final cleanFront = _requiredText(front, 'Question');
    final cleanBack = _requiredText(back, 'Answer');

    final deckRef = await _requireOwnedDeck(deckId, uid);

    _requireSameUser(uid);

    await deckRef.collection('cards').add({
      'deckId': deckId,
      'front': cleanFront,
      'back': cleanBack,
      'sourceNoteId': null,
      'createdAt': FieldValue.serverTimestamp(),
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  Future<void> updateFlashcard({
    required String deckId,
    required String cardId,
    required String front,
    required String back,
  }) async {
    final uid = _uid;

    final cleanFront = _requiredText(front, 'Question');
    final cleanBack = _requiredText(back, 'Answer');

    final deckRef = _deckRef(deckId);
    final cardRef = deckRef.collection('cards').doc(_documentId(cardId));

    final progressRef = _progressRef(uid: uid, deckId: deckId, cardId: cardId);

    await _db.runTransaction<void>((transaction) async {
      _requireSameUser(uid);

      final parent = await transaction.get(deckRef);
      final card = await transaction.get(cardRef);

      _requireSameUser(uid);

      if (!parent.exists ||
          parent.data()?['ownerId'] != uid ||
          parent.data()?['deleting'] == true) {
        throw StateError('Deck unavailable.');
      }

      if (!card.exists || card.data()?['deckId'] != deckId) {
        throw StateError('Flashcard not found.');
      }

      final previous = card.data()!;

      final changed =
          previous['front'] != cleanFront || previous['back'] != cleanBack;

      if (!changed) return;

      transaction.delete(progressRef);

      transaction.update(cardRef, {
        'front': cleanFront,
        'back': cleanBack,
        'updatedAt': FieldValue.serverTimestamp(),
      });
    });
  }

  Future<void> deleteFlashcard({
    required String deckId,
    required String cardId,
  }) async {
    final uid = _uid;

    final deckRef = _deckRef(deckId);
    final cardRef = deckRef.collection('cards').doc(_documentId(cardId));

    final progressRef = _progressRef(uid: uid, deckId: deckId, cardId: cardId);

    await _db.runTransaction<void>((transaction) async {
      _requireSameUser(uid);

      final parent = await transaction.get(deckRef);
      final card = await transaction.get(cardRef);

      _requireSameUser(uid);

      if (!parent.exists ||
          parent.data()?['ownerId'] != uid ||
          parent.data()?['deleting'] == true) {
        throw StateError('Deck unavailable.');
      }

      if (!card.exists || card.data()?['deckId'] != deckId) {
        throw StateError('Flashcard not found.');
      }

      transaction.delete(progressRef);
      transaction.delete(cardRef);
    });
  }

  Future<List<StudyProgress>> fetchProgress({required String deckId}) async {
    final uid = _uid;

    await _requireOwnedDeck(deckId, uid);

    final snapshot = await _getQuery(_progressQuery(uid: uid, deckId: deckId));

    _requireSameUser(uid);

    final records = <StudyProgress>[];

    for (final document in snapshot.docs) {
      if (!snapshot.metadata.isFromCache &&
          document.metadata.hasPendingWrites) {
        throw StateError('Study results are awaiting confirmation.');
      }

      final progress = FirestoreStudyMapper.progressFromMap(
        expectedUserId: uid,
        expectedDeckId: deckId,
        data: document.data(),
      );

      final expectedId = StudyProgressKey.build(
        userId: uid,
        deckId: deckId,
        cardId: progress.cardId,
      );

      if (document.id != expectedId) {
        throw const FormatException('Invalid progress document identity.');
      }

      records.add(progress);
    }

    records.sort((a, b) => a.cardId.compareTo(b.cardId));

    return List<StudyProgress>.unmodifiable(records);
  }

  Future<void> saveSessionResults({
    required String deckId,
    required Map<String, StudyResult> results,
    Map<String, Flashcard>? expectedCards,
    int focusMinutes = 0,
  }) async {
    final uid = _uid;

    if (focusMinutes < 0 || focusMinutes > 180) {
      throw ArgumentError('Focus minutes must be between 0 and 180.');
    }

    if (results.isEmpty) {
      throw ArgumentError('Session results cannot be empty.');
    }

    final sessionResults = Map<String, StudyResult>.unmodifiable(results);

    final expected = expectedCards == null
        ? null
        : Map<String, Flashcard>.unmodifiable(expectedCards);

    if (expected != null && expected.length != sessionResults.length) {
      throw ArgumentError('Session snapshot mismatch.');
    }

    await _refreshVerifiedSession(uid);
    final deckRef = _deckRef(deckId);
    final DateTime activityDate = DateTime.now();

    // Validate every identity before starting any write.
    final progressIds = <String, String>{};

    for (final cardId in sessionResults.keys) {
      _documentId(cardId);

      progressIds[cardId] = StudyProgressKey.build(
        userId: uid,
        deckId: deckId,
        cardId: cardId,
      );
    }

    // Chunk into batches of maxSessionResults (10) so larger decks (>10 cards)
    // stay within Firestore's 20-getAfter() security-rule limit per transaction.
    final List<MapEntry<String, StudyResult>> allEntries = sessionResults
        .entries
        .toList(growable: false);
    for (
      int offset = 0;
      offset < allEntries.length;
      offset += maxSessionResults
    ) {
      final int end = min(offset + maxSessionResults, allEntries.length);
      final List<MapEntry<String, StudyResult>> chunk = allEntries.sublist(
        offset,
        end,
      );

      await _db.runTransaction<void>((transaction) async {
        _requireSameUser(uid);

        final deckSnapshot = await transaction.get(deckRef);

        _requireSameUser(uid);

        if (!deckSnapshot.exists || deckSnapshot.data()?['ownerId'] != uid) {
          throw StateError('Deck not found or access denied.');
        }

        if (deckSnapshot.data()?['deleting'] == true) {
          throw StateError('This deck is being deleted.');
        }
        // Read the current card and its previous schedule before any writes.
        final Map<String, StudyProgress?> previousProgress =
            <String, StudyProgress?>{};
        for (final entry in chunk) {
          final String cardId = entry.key;
          final cardRef = deckRef.collection('cards').doc(cardId);
          final progressRef = _db
              .collection('progress')
              .doc(progressIds[cardId]!);

          final cardSnapshot = await transaction.get(cardRef);
          final progressSnapshot = await transaction.get(progressRef);

          _requireSameUser(uid);

          if (!cardSnapshot.exists ||
              cardSnapshot.data()?['deckId'] != deckId) {
            throw StateError(
              'A flashcard is missing or belongs '
              'to another deck.',
            );
          }

          if (expected != null) {
            final original = expected[cardId];
            final current = cardSnapshot.data()!;

            if (original == null ||
                original.id != cardId ||
                original.deckId != deckId ||
                original.front != current['front'] ||
                original.back != current['back']) {
              throw StateError('Flashcard content changed during study.');
            }
          }

          previousProgress[cardId] = progressSnapshot.exists
              ? FirestoreStudyMapper.progressFromMap(
                  expectedUserId: uid,
                  expectedDeckId: deckId,
                  data: progressSnapshot.data()!,
                )
              : null;
        }

        _requireSameUser(uid);
        final DateTime reviewedAt = DateTime.now().toUtc();

        for (final entry in chunk) {
          final progressRef = _db
              .collection('progress')
              .doc(progressIds[entry.key]!);
          final StudyProgress scheduled = SpacedRepetitionScheduler.schedule(
            userId: uid,
            deckId: deckId,
            cardId: entry.key,
            result: entry.value,
            reviewedAt: reviewedAt,
            previous: previousProgress[entry.key],
          );

          transaction.set(progressRef, {
            'userId': uid,
            'deckId': deckId,
            'cardId': entry.key,
            'lastResult': FirestoreStudyMapper.encodeStudyResult(entry.value),
            'lastReviewedAt': FieldValue.serverTimestamp(),
            'nextReviewAt': Timestamp.fromDate(scheduled.nextReviewAt!),
            'repetitionCount': scheduled.repetitionCount,
            'easeFactor': scheduled.easeFactor,
            'intervalDays': scheduled.intervalDays,
          });
        }
      });
    }

    // Progress is the primary save. Streak totals are a separate, best-effort
    // write so a missing or not-yet-deployed studyDays rule cannot roll back
    // the learner's card results.
    try {
      await _recordStudyActivity(
        uid: uid,
        date: activityDate,
        cardsReviewed: sessionResults.length,
        focusMinutes: focusMinutes,
      );
    } catch (error) {
      if (kDebugMode) {
        debugPrint(
          'Study activity update failed after progress was saved: '
          '${error.runtimeType}: $error',
        );
      }
    }
  }

  Future<void> _recordStudyActivity({
    required String uid,
    required DateTime date,
    int cardsReviewed = 0,
    int focusMinutes = 0,
  }) async {
    if (cardsReviewed < 0 || focusMinutes < 0) {
      throw ArgumentError('Study activity totals cannot be negative.');
    }
    if (cardsReviewed == 0 && focusMinutes == 0) return;

    _requireSameUser(uid);
    final String dayKey = _studyDayKey(date);
    final DocumentReference<Map<String, dynamic>> activityRef = _studyDays(uid)
        .doc(dayKey);

    final Map<String, Object?> incrementPayload = <String, Object?>{
      'cardsReviewed': FieldValue.increment(cardsReviewed),
      'focusMinutes': FieldValue.increment(focusMinutes),
      'updatedAt': FieldValue.serverTimestamp(),
    };

    try {
      // Update first so we never trigger a read on a non-existent document.
      await activityRef.update(incrementPayload);
    } on FirebaseException catch (error) {
      if (error.code != 'not-found') rethrow;
      _requireSameUser(uid);
      try {
        await activityRef.set(<String, Object?>{
          'userId': uid,
          'dayKey': dayKey,
          'cardsReviewed': cardsReviewed,
          'focusMinutes': focusMinutes,
          'updatedAt': FieldValue.serverTimestamp(),
        });
      } on FirebaseException catch (createError) {
        // If a concurrent session created today's doc first, apply the
        // atomic increment against it.
        if (createError.code != 'already-exists' &&
            createError.code != 'permission-denied') {
          rethrow;
        }
        _requireSameUser(uid);
        await activityRef.update(incrementPayload);
      }
    }
    _requireSameUser(uid);
  }

  Future<StudyStreak> fetchStudyStreak() async {
    final String uid = _uid;
    final QuerySnapshot<Map<String, dynamic>> snapshot = await _getQuery(
      _studyDays(uid).where('userId', isEqualTo: uid),
    );
    _requireSameUser(uid);
    for (final QueryDocumentSnapshot<Map<String, dynamic>> document
        in snapshot.docs) {
      if (document.data()['userId'] != uid ||
          document.data()['dayKey'] != document.id) {
        throw const FormatException('Invalid study activity record.');
      }
    }
    return StudyStreak.fromDailyActivities(
      snapshot.docs.map((document) => <String, Object?>{...document.data()}),
    );
  }

  Future<StudyInsights> fetchStudyInsights() async {
    final String uid = _uid;
    final List<dynamic> results = await Future.wait<dynamic>(<Future<dynamic>>[
      _getQuery(_studyDays(uid).where('userId', isEqualTo: uid)),
      _getQuery(_db.collection('subjects').where('ownerId', isEqualTo: uid)),
      fetchDecks(),
    ]);
    _requireSameUser(uid);

    final QuerySnapshot<Map<String, dynamic>> activitySnapshot = results[0];
    final QuerySnapshot<Map<String, dynamic>> subjectSnapshot = results[1];
    final List<Deck> decks = results[2];
    final Map<String, String> subjectNames = <String, String>{
      for (final QueryDocumentSnapshot<Map<String, dynamic>> document
          in subjectSnapshot.docs)
        document.id: (document.data()['title'] as String?)?.trim() ?? '',
    };

    final DateTime today = DateTime.now();
    final DateTime firstDay = DateTime(
      today.year,
      today.month,
      today.day,
    ).subtract(const Duration(days: 13));
    final List<StudyDayInsight> activity = <StudyDayInsight>[];
    for (final QueryDocumentSnapshot<Map<String, dynamic>> document
        in activitySnapshot.docs) {
      final Map<String, dynamic> data = document.data();
      if (data['userId'] != uid || data['dayKey'] != document.id) {
        throw const FormatException('Invalid study activity record.');
      }
      final Object? rawDay = data['dayKey'];
      if (rawDay is! String || rawDay.length != 8) continue;
      final DateTime? date = DateTime.tryParse(
        '${rawDay.substring(0, 4)}-${rawDay.substring(4, 6)}-${rawDay.substring(6, 8)}',
      );
      if (date == null || date.isBefore(firstDay) || date.isAfter(today)) {
        continue;
      }
      activity.add(
        StudyDayInsight(
          dayKey: rawDay,
          cardsReviewed: (data['cardsReviewed'] as num?)?.toInt() ?? 0,
          focusMinutes: (data['focusMinutes'] as num?)?.toInt() ?? 0,
        ),
      );
    }
    activity.sort(
      (StudyDayInsight a, StudyDayInsight b) => a.dayKey.compareTo(b.dayKey),
    );

    final Map<String, Map<String, int>> subjectTotals =
        <String, Map<String, int>>{};
    for (final Deck deck in decks.where((Deck deck) => !deck.isInTrash)) {
      final String subjectId = deck.subjectId ?? '';
      final String subjectName = subjectNames[subjectId]?.isNotEmpty == true
          ? subjectNames[subjectId]!
          : 'Other subjects';
      final Map<String, int> totals = subjectTotals.putIfAbsent(
        subjectName,
        () => <String, int>{'cards': 0, 'reviewed': 0, 'mastered': 0},
      );
      final QuerySnapshot<Map<String, dynamic>> cards = await _getQuery(
        _deckRef(deck.id).collection('cards'),
      );
      _requireSameUser(uid);
      final Set<String> cardIds = cards.docs
          .map((QueryDocumentSnapshot<Map<String, dynamic>> doc) => doc.id)
          .toSet();
      totals['cards'] = totals['cards']! + cardIds.length;

      final List<StudyProgress> progress = (await fetchProgress(
        deckId: deck.id,
      )).where((StudyProgress item) => cardIds.contains(item.cardId)).toList();
      totals['reviewed'] = totals['reviewed']! + progress.length;
      totals['mastered'] =
          totals['mastered']! +
          progress
              .where(
                (StudyProgress item) => item.lastResult == StudyResult.gotIt,
              )
              .length;
    }

    final List<SubjectStudyInsight> subjectInsights =
        subjectTotals.entries
            .map(
              (MapEntry<String, Map<String, int>> entry) => SubjectStudyInsight(
                subjectName: entry.key,
                totalCards: entry.value['cards']!,
                reviewedCards: entry.value['reviewed']!,
                masteredCards: entry.value['mastered']!,
              ),
            )
            .toList()
          ..sort(
            (SubjectStudyInsight a, SubjectStudyInsight b) =>
                a.subjectName.compareTo(b.subjectName),
          );

    _requireSameUser(uid);
    return StudyInsights(
      recentActivity: List<StudyDayInsight>.unmodifiable(activity),
      subjects: List<SubjectStudyInsight>.unmodifiable(subjectInsights),
    );
  }

  Future<StudyGoal> fetchStudyGoal() async {
    final String uid = _uid;
    final DocumentSnapshot<Map<String, dynamic>> snapshot = await _getDoc(
      _studyGoalRef(uid),
    );
    _requireSameUser(uid);
    if (!snapshot.exists) return StudyGoal.defaults;
    final Map<String, dynamic> data = snapshot.data()!;
    final Object? cards = data['weeklyCardTarget'];
    final Object? minutes = data['weeklyFocusMinuteTarget'];
    if (data['userId'] != uid || cards is! int || minutes is! int) {
      throw const FormatException('Invalid study goal record.');
    }
    final StudyGoal goal = StudyGoal(
      weeklyCardTarget: cards,
      weeklyFocusMinuteTarget: minutes,
    );
    if (cards < 0 ||
        cards > 5000 ||
        minutes < 0 ||
        minutes > 3000 ||
        !goal.hasAtLeastOneTarget) {
      throw const FormatException('Study goal values are out of range.');
    }
    return goal;
  }

  Future<void> saveStudyGoal(StudyGoal goal) async {
    if (goal.weeklyCardTarget < 0 ||
        goal.weeklyCardTarget > 5000 ||
        goal.weeklyFocusMinuteTarget < 0 ||
        goal.weeklyFocusMinuteTarget > 3000 ||
        !goal.hasAtLeastOneTarget) {
      throw ArgumentError('Set a valid weekly card or focus-time target.');
    }
    final String uid = _uid;
    _requireSameUser(uid);
    await _studyGoalRef(uid).set(<String, Object?>{
      'userId': uid,
      'weeklyCardTarget': goal.weeklyCardTarget,
      'weeklyFocusMinuteTarget': goal.weeklyFocusMinuteTarget,
      'updatedAt': FieldValue.serverTimestamp(),
    });
    _requireSameUser(uid);
  }

  Future<void> recordFocusSession({required int focusMinutes}) async {
    if (focusMinutes < 1 || focusMinutes > 120) {
      throw ArgumentError('Focus minutes must be between 1 and 120.');
    }
    await _recordStudyActivity(
      uid: _uid,
      date: DateTime.now(),
      focusMinutes: focusMinutes,
    );
  }

  Future<List<Flashcard>> fetchCardsNeedingReview({
    required String deckId,
  }) async {
    final uid = _uid;

    final progress = await fetchProgress(deckId: deckId);

    _requireSameUser(uid);

    final reviewIds = progress
        .where((item) => item.lastResult == StudyResult.stillLearning)
        .map((item) => item.cardId)
        .toSet();

    if (reviewIds.isEmpty) {
      return const <Flashcard>[];
    }

    final cards = await fetchFlashcards(deckId: deckId);

    _requireSameUser(uid);

    return List<Flashcard>.unmodifiable(
      cards.where((card) => reviewIds.contains(card.id)),
    );
  }
}
