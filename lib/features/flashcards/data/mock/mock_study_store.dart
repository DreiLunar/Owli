import '../../domain/models/deck.dart';
import '../../domain/models/flashcard.dart';
import '../../domain/models/study_progress.dart';
import '../../domain/models/study_goal.dart';
import '../../domain/models/study_streak.dart';
import '../../domain/services/spaced_repetition_scheduler.dart';

class MockStudyStore {
  MockStudyStore({
    List<Deck> initialDecks = const <Deck>[],
    List<Flashcard> initialFlashcards = const <Flashcard>[],
  }) : _decks = List<Deck>.of(initialDecks),
       _flashcards = List<Flashcard>.of(initialFlashcards);

  final List<Deck> _decks;

  final List<Flashcard> _flashcards;

  final Map<(String, String, String), StudyProgress> _studyProgress = {};
  final Map<(String, String), Map<String, int>> _studyDays = {};
  final Map<String, StudyGoal> _studyGoals = {};

  int _nextDeckId = 1;
  int _nextCardId = 1;

  List<Deck> get decks => List<Deck>.unmodifiable(_decks);

  int get totalCardCount => _flashcards.length;

  // READ FLASHCARDS
  List<Flashcard> cardsForDeck(String deckId) {
    return List<Flashcard>.unmodifiable(
      _flashcards.where((card) => card.deckId == deckId),
    );
  }

  int cardCountForDeck(String deckId) {
    return _flashcards.where((card) => card.deckId == deckId).length;
  }

  Deck createDeck({
    required String title,
    String description = '',
    String ownerId = 'mock_user',
    String? subjectId,
  }) {
    final cleanTitle = title.trim();

    if (cleanTitle.isEmpty) {
      throw ArgumentError('Deck title cannot be empty.');
    }

    if (ownerId.trim().isEmpty) {
      throw ArgumentError('Owner ID cannot be empty.');
    }

    final now = DateTime.now();

    final deck = Deck(
      id: 'mock_deck_${_nextDeckId++}',
      ownerId: ownerId.trim(),
      subjectId: subjectId,
      title: cleanTitle,
      description: description.trim(),
      createdAt: now,
      updatedAt: now,
    );

    _decks.insert(0, deck);

    return deck;
  }

  Deck updateDeck({
    required String deckId,
    required String title,
    String description = '',
  }) {
    final cleanTitle = title.trim();

    if (cleanTitle.isEmpty) {
      throw ArgumentError('Deck title cannot be empty.');
    }

    final index = _decks.indexWhere((deck) => deck.id == deckId);

    if (index == -1) {
      throw StateError('Deck not found.');
    }

    final existingDeck = _decks[index];

    final updatedDeck = Deck(
      id: existingDeck.id,
      ownerId: existingDeck.ownerId,
      subjectId: existingDeck.subjectId,
      title: cleanTitle,
      description: description.trim(),
      createdAt: existingDeck.createdAt,
      updatedAt: DateTime.now(),
      isDeleting: existingDeck.isDeleting,
      isArchived: existingDeck.isArchived,
      deletedAt: existingDeck.deletedAt,
      purgeAt: existingDeck.purgeAt,
    );

    _decks[index] = updatedDeck;

    return updatedDeck;
  }

  void updateDeckLifecycle(
    String deckId, {
    bool? isArchived,
    DateTime? deletedAt,
    bool clearDeletedAt = false,
    DateTime? purgeAt,
    bool clearPurgeAt = false,
  }) {
    final int index = _decks.indexWhere((Deck deck) => deck.id == deckId);
    if (index == -1) throw StateError('Deck not found.');
    _decks[index] = _decks[index].copyWith(
      isArchived: isArchived,
      deletedAt: deletedAt,
      clearDeletedAt: clearDeletedAt,
      purgeAt: purgeAt,
      clearPurgeAt: clearPurgeAt,
    );
  }

  void deleteDeck(String deckId) {
    final index = _decks.indexWhere((deck) => deck.id == deckId);

    if (index == -1) {
      throw StateError('Deck not found.');
    }

    _studyProgress.removeWhere((key, progress) => progress.deckId == deckId);

    _flashcards.removeWhere((card) => card.deckId == deckId);

    _decks.removeAt(index);
  }

  Flashcard createFlashcard({
    required String deckId,
    required String front,
    required String back,
  }) {
    final cleanFront = front.trim();
    final cleanBack = back.trim();

    if (cleanFront.isEmpty) {
      throw ArgumentError('Flashcard question cannot be empty.');
    }

    if (cleanBack.isEmpty) {
      throw ArgumentError('Flashcard answer cannot be empty.');
    }

    final deckExists = _decks.any((deck) => deck.id == deckId);

    if (!deckExists) {
      throw StateError('Deck not found.');
    }

    final now = DateTime.now();

    final flashcard = Flashcard(
      id: 'mock_card_${_nextCardId++}',
      deckId: deckId,
      front: cleanFront,
      back: cleanBack,
      createdAt: now,
      updatedAt: now,
    );

    _flashcards.add(flashcard);

    return flashcard;
  }

  int _findFlashcardIndex({required String deckId, required String cardId}) {
    final index = _flashcards.indexWhere(
      (card) => card.id == cardId && card.deckId == deckId,
    );

    if (index == -1) {
      throw StateError('Flashcard not found in this deck.');
    }

    return index;
  }

  Flashcard updateFlashcard({
    required String deckId,
    required String cardId,
    required String front,
    required String back,
  }) {
    final cleanFront = front.trim();
    final cleanBack = back.trim();

    if (cleanFront.isEmpty) {
      throw ArgumentError('Flashcard question cannot be empty.');
    }

    if (cleanBack.isEmpty) {
      throw ArgumentError('Flashcard answer cannot be empty.');
    }

    final index = _findFlashcardIndex(deckId: deckId, cardId: cardId);

    final existingCard = _flashcards[index];

    final updatedCard = Flashcard(
      id: existingCard.id,
      deckId: existingCard.deckId,
      sourceNoteId: existingCard.sourceNoteId,
      front: cleanFront,
      back: cleanBack,
      createdAt: existingCard.createdAt,
      updatedAt: DateTime.now(),
    );

    _flashcards[index] = updatedCard;

    // Previous recall may no longer apply
    // when the learning content changes.
    if (existingCard.front != updatedCard.front ||
        existingCard.back != updatedCard.back) {
      _removeCardProgress(deckId: deckId, cardId: cardId);
    }

    return updatedCard;
  }

  void deleteFlashcard({required String deckId, required String cardId}) {
    final index = _findFlashcardIndex(deckId: deckId, cardId: cardId);

    _removeCardProgress(deckId: deckId, cardId: cardId);

    _flashcards.removeAt(index);
  }

  void saveSessionResults({
    required String userId,
    required String deckId,
    required Map<String, StudyResult> results,
    DateTime? reviewedAt,
    int focusMinutes = 0,
  }) {
    if (userId.trim().isEmpty) {
      throw ArgumentError('User ID cannot be empty.');
    }

    if (results.isEmpty) {
      throw ArgumentError('Session results cannot be empty.');
    }

    final deckExists = _decks.any((deck) => deck.id == deckId);

    if (!deckExists) {
      throw StateError('Deck not found.');
    }

    // Validate all cards before writing any progress.
    for (final cardId in results.keys) {
      _findFlashcardIndex(deckId: deckId, cardId: cardId);
    }

    final DateTime timestamp = (reviewedAt ?? DateTime.now()).toUtc();

    for (final entry in results.entries) {
      final StudyProgress? previous = progressForCard(
        userId: userId,
        deckId: deckId,
        cardId: entry.key,
      );
      final StudyProgress progress = SpacedRepetitionScheduler.schedule(
        userId: userId,
        deckId: deckId,
        cardId: entry.key,
        result: entry.value,
        reviewedAt: timestamp,
        previous: previous,
      );

      _studyProgress[(userId, deckId, entry.key)] = progress;
    }
    recordStudyActivity(userId: userId, cardsReviewed: results.length);
    if (focusMinutes > 0) {
      recordStudyActivity(userId: userId, focusMinutes: focusMinutes);
    }
  }

  void recordStudyActivity({
    required String userId,
    int cardsReviewed = 0,
    int focusMinutes = 0,
    DateTime? date,
  }) {
    if (cardsReviewed < 0 || focusMinutes < 0) {
      throw ArgumentError('Study activity totals cannot be negative.');
    }
    if (cardsReviewed == 0 && focusMinutes == 0) return;
    final DateTime day = date ?? DateTime.now();
    final String dayKey =
        '${day.year.toString().padLeft(4, '0')}'
        '${day.month.toString().padLeft(2, '0')}'
        '${day.day.toString().padLeft(2, '0')}';
    final Map<String, int> totals = _studyDays.putIfAbsent((
      userId,
      dayKey,
    ), () => <String, int>{'cardsReviewed': 0, 'focusMinutes': 0});
    totals['cardsReviewed'] = totals['cardsReviewed']! + cardsReviewed;
    totals['focusMinutes'] = totals['focusMinutes']! + focusMinutes;
  }

  StudyStreak studyStreak(String userId) => StudyStreak.fromDailyActivities(
    _studyDays.entries
        .where((entry) => entry.key.$1 == userId)
        .map(
          (entry) => <String, Object?>{'dayKey': entry.key.$2, ...entry.value},
        ),
  );

  List<Map<String, Object?>> studyActivities(String userId) => _studyDays
      .entries
      .where((entry) => entry.key.$1 == userId)
      .map(
        (entry) => <String, Object?>{
          'dayKey': entry.key.$2,
          'cardsReviewed': entry.value['cardsReviewed'] ?? 0,
          'focusMinutes': entry.value['focusMinutes'] ?? 0,
        },
      )
      .toList(growable: false);

  StudyGoal studyGoal(String userId) =>
      _studyGoals[userId] ?? StudyGoal.defaults;

  void setStudyGoal(String userId, StudyGoal goal) {
    _studyGoals[userId] = goal;
  }

  StudyProgress? progressForCard({
    required String userId,
    required String deckId,
    required String cardId,
  }) {
    return _studyProgress[(userId, deckId, cardId)];
  }

  List<StudyProgress> progressForDeck({
    required String userId,
    required String deckId,
  }) {
    return List<StudyProgress>.unmodifiable(
      _studyProgress.values.where(
        (progress) => progress.userId == userId && progress.deckId == deckId,
      ),
    );
  }

  List<Flashcard> cardsNeedingReview({
    required String userId,
    required String deckId,
  }) {
    return List<Flashcard>.unmodifiable(
      _flashcards.where(
        (card) =>
            card.deckId == deckId &&
            progressForCard(
                  userId: userId,
                  deckId: deckId,
                  cardId: card.id,
                )?.lastResult ==
                StudyResult.stillLearning,
      ),
    );
  }

  void _removeCardProgress({required String deckId, required String cardId}) {
    _studyProgress.removeWhere(
      (key, progress) => progress.deckId == deckId && progress.cardId == cardId,
    );
  }
}
