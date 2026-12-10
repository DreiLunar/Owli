import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:owli/core/theme/app_colors.dart';
import 'package:owli/core/widgets/owli_mascot_badge.dart';
import 'package:owli/features/flashcards/data/mock/mock_study_store.dart';
import 'package:owli/features/flashcards/domain/models/flashcard.dart';
import 'package:owli/features/flashcards/domain/models/study_progress.dart';
import 'package:owli/features/flashcards/domain/services/study_session_controller.dart';
import 'package:owli/features/flashcards/presentation/screens/create_flashcard_screen.dart';
import 'package:owli/features/flashcards/presentation/screens/deck_details_screen.dart';
import 'package:owli/features/flashcards/presentation/screens/study_session_screen.dart';

import 'test_study_fixtures.dart';

void main() {
  late MockStudyStore store;
  late StudySessionController session;

  setUp(() {
    store = createTestStudyStore();

    session = StudySessionController(
      deckId: 'deck_001',
      cards: store.cardsForDeck('deck_001'),
    );
  });

  Future<void> configureViewport(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1200));

    addTearDown(() {
      return tester.binding.setSurfaceSize(null);
    });
  }

  Future<void> pumpStudyScreen(WidgetTester tester) async {
    await configureViewport(tester);

    await tester.pumpWidget(
      MaterialApp(
        home: StudySessionScreen(
          deckTitle: 'Automata Theory',
          session: session,
        ),
      ),
    );

    await tester.pumpAndSettle();
  }

  Future<void> tapControl(WidgetTester tester, String key) async {
    final finder = find.byKey(ValueKey(key));

    if (finder.evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        finder,
        150,
        scrollable: find.byType(Scrollable).first,
      );
    }

    await tester.ensureVisible(finder);
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  group('Study Session Screen', () {
    testWidgets('Initially displays question and hides answer', (tester) async {
      await pumpStudyScreen(tester);

      expect(find.text('FRONT'), findsOneWidget);

      expect(find.text('What is a DFA?'), findsOneWidget);

      expect(find.text('A deterministic finite automaton.'), findsNothing);

      expect(find.text('1 of 2'), findsOneWidget);

      expect(session.isAnswerVisible, isFalse);
    });

    testWidgets('Tapping card reveals and hides answer', (tester) async {
      await pumpStudyScreen(tester);

      final flashcard = find.byKey(const ValueKey('study_flashcard'));

      await tester.tap(flashcard);
      await tester.pumpAndSettle();

      expect(session.isAnswerVisible, isTrue);

      expect(find.text('BACK'), findsOneWidget);

      expect(find.text('A deterministic finite automaton.'), findsOneWidget);

      expect(find.text('Flip back to question'), findsOneWidget);

      await tester.tap(flashcard);
      await tester.pumpAndSettle();

      expect(session.isAnswerVisible, isFalse);

      expect(find.text('FRONT'), findsOneWidget);

      expect(find.text('What is a DFA?'), findsOneWidget);

      expect(find.text('A deterministic finite automaton.'), findsNothing);
    });

    testWidgets('Reveal Answer button flips to back and card flips back', (
      tester,
    ) async {
      await pumpStudyScreen(tester);

      final button = find.byKey(const ValueKey('toggle_answer_button'));

      expect(find.text('Reveal Answer'), findsOneWidget);

      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();

      expect(session.isAnswerVisible, isTrue);

      expect(find.text('How did you do?'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('study_flashcard')));
      await tester.pumpAndSettle();

      expect(session.isAnswerVisible, isFalse);

      expect(find.text('Reveal Answer'), findsOneWidget);
    });

    testWidgets('Revealing an answer does not change progress', (tester) async {
      await pumpStudyScreen(tester);

      await tester.tap(find.byKey(const ValueKey('study_flashcard')));

      await tester.pumpAndSettle();

      expect(session.reviewedCards, 0);
      expect(session.remainingCards, 2);
      expect(session.progress, 0.0);

      final indicator = tester.widget<LinearProgressIndicator>(
        find.byType(LinearProgressIndicator),
      );

      expect(indicator.value, 0.0);
    });

    testWidgets('Start study opens a fresh session', (tester) async {
      await configureViewport(tester);

      await tester.pumpWidget(
        MaterialApp(
          home: DeckDetailsScreen(deck: store.decks.first, store: store),
        ),
      );

      await tester.pumpAndSettle();

      await tapControl(tester, 'start_study_button');

      expect(find.byType(StudySessionScreen), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('study_flashcard')));

      await tester.pumpAndSettle();

      expect(find.text('BACK'), findsOneWidget);

      await tester.pageBack();
      await tester.pumpAndSettle();

      expect(find.byType(DeckDetailsScreen), findsOneWidget);

      await tapControl(tester, 'start_study_button');

      expect(find.text('FRONT'), findsOneWidget);

      expect(find.text('1 of 2'), findsOneWidget);
    });

    testWidgets('Start study is disabled for an empty deck', (tester) async {
      await configureViewport(tester);

      final emptyDeck = store.createDeck(title: 'Empty Deck');

      await tester.pumpWidget(
        MaterialApp(
          home: DeckDetailsScreen(deck: emptyDeck, store: store),
        ),
      );

      await tester.pumpAndSettle();

      final button = tester.widget<FilledButton>(
        find.byKey(const ValueKey('start_study_button')),
      );

      expect(button.onPressed, isNull);

      expect(
        find.text('Add at least one flashcard to start studying.'),
        findsOneWidget,
      );
    });
  });

  group('Study Session Rating', () {
    final gotItButton = find.byKey(const ValueKey('got_it_button'));

    final stillLearningButton = find.byKey(
      const ValueKey('still_learning_button'),
    );

    testWidgets('Ratings are hidden until the answer is visible', (
      tester,
    ) async {
      await pumpStudyScreen(tester);

      expect(gotItButton, findsNothing);
      expect(stillLearningButton, findsNothing);

      await tapControl(tester, 'toggle_answer_button');

      expect(tester.widget<FilledButton>(gotItButton).onPressed, isNotNull);

      expect(
        tester.widget<OutlinedButton>(stillLearningButton).onPressed,
        isNotNull,
      );

      await tester.tap(find.byKey(const ValueKey('study_flashcard')));
      await tester.pumpAndSettle();

      expect(gotItButton, findsNothing);
      expect(stillLearningButton, findsNothing);
    });

    testWidgets('Got It records outcome and advances the card', (tester) async {
      await pumpStudyScreen(tester);

      await tapControl(tester, 'toggle_answer_button');

      await tapControl(tester, 'got_it_button');

      expect(session.gotItCount, 1);
      expect(session.reviewedCards, 1);
      expect(session.currentCardNumber, 2);
      expect(session.isAnswerVisible, isFalse);

      expect(find.text('What is an alphabet?'), findsOneWidget);

      expect(find.text('2 of 2'), findsOneWidget);

      final indicator = tester.widget<LinearProgressIndicator>(
        find.byType(LinearProgressIndicator),
      );

      expect(indicator.value, 0.5);
    });

    testWidgets('Still Learning records outcome and advances', (tester) async {
      await pumpStudyScreen(tester);

      await tapControl(tester, 'toggle_answer_button');

      await tapControl(tester, 'still_learning_button');

      expect(session.stillLearningCount, 1);
      expect(session.gotItCount, 0);
      expect(session.reviewedCards, 1);
      expect(session.currentCardNumber, 2);

      expect(session.results['card_001'], StudyResult.stillLearning);

      expect(session.isAnswerVisible, isFalse);
    });

    testWidgets('Duplicate button callbacks cannot rate another card', (
      tester,
    ) async {
      await pumpStudyScreen(tester);

      await tapControl(tester, 'toggle_answer_button');

      final callback = tester.widget<FilledButton>(gotItButton).onPressed!;

      // Simulate two rapid submissions.
      callback();
      callback();

      await tester.pumpAndSettle();

      expect(session.reviewedCards, 1);
      expect(session.gotItCount, 1);
      expect(session.currentCardNumber, 2);
      expect(session.isAnswerVisible, isFalse);

      expect(tester.takeException(), isNull);
    });

    testWidgets('Complete a session with mixed ratings', (tester) async {
      await pumpStudyScreen(tester);

      await tapControl(tester, 'toggle_answer_button');

      await tapControl(tester, 'got_it_button');

      await tapControl(tester, 'toggle_answer_button');

      await tapControl(tester, 'still_learning_button');

      expect(session.isCompleted, isTrue);
      expect(session.reviewedCards, 2);
      expect(session.gotItCount, 1);
      expect(session.stillLearningCount, 1);
      expect(session.recallPercentage, 50.0);
      expect(session.progress, 1.0);

      expect(find.text('Session Complete!'), findsOneWidget);
      expect(find.text('50%'), findsOneWidget);
      expect(find.text('got it'), findsOneWidget);

      expect(gotItButton, findsNothing);
      expect(stillLearningButton, findsNothing);
    });

    testWidgets('Study Again resets the completed session', (tester) async {
      await pumpStudyScreen(tester);

      await tapControl(tester, 'toggle_answer_button');

      await tapControl(tester, 'got_it_button');

      await tapControl(tester, 'toggle_answer_button');

      await tapControl(tester, 'still_learning_button');

      await tapControl(tester, 'study_again_button');

      expect(session.isCompleted, isFalse);
      expect(session.currentCardNumber, 1);
      expect(session.reviewedCards, 0);
      expect(session.gotItCount, 0);
      expect(session.stillLearningCount, 0);
      expect(session.isAnswerVisible, isFalse);

      expect(find.text('What is a DFA?'), findsOneWidget);
      expect(find.text('1 of 2'), findsOneWidget);
    });

    testWidgets('Complete a single-card study session', (tester) async {
      session = StudySessionController(
        deckId: 'deck_001',
        cards: [store.cardsForDeck('deck_001').first],
      );

      await pumpStudyScreen(tester);

      await tapControl(tester, 'toggle_answer_button');

      await tapControl(tester, 'got_it_button');

      expect(session.isCompleted, isTrue);
      expect(session.reviewedCards, 1);
      expect(session.recallPercentage, 100.0);

      expect(find.text('Session Complete!'), findsOneWidget);
      expect(find.text('100%'), findsOneWidget);
    });

    testWidgets('Back to Study Decks returns the user to Deck Details', (
      tester,
    ) async {
      await configureViewport(tester);

      await tester.pumpWidget(
        MaterialApp(
          home: DeckDetailsScreen(deck: store.decks.first, store: store),
        ),
      );

      await tester.pumpAndSettle();

      await tapControl(tester, 'start_study_button');

      await tapControl(tester, 'toggle_answer_button');

      await tapControl(tester, 'got_it_button');

      await tapControl(tester, 'toggle_answer_button');

      await tapControl(tester, 'still_learning_button');

      await tapControl(tester, 'finish_study_button');

      expect(find.byType(DeckDetailsScreen), findsOneWidget);

      expect(find.byType(StudySessionScreen), findsNothing);

      expect(store.cardCountForDeck('deck_001'), 2);
    });
  });

  group('Study Progress Integration', () {
    Future<void> openDeck(WidgetTester tester) async {
      await configureViewport(tester);

      await tester.pumpWidget(
        MaterialApp(
          home: DeckDetailsScreen(deck: store.decks.first, store: store),
        ),
      );

      await tester.pumpAndSettle();
    }

    Future<void> completeMixedSession(WidgetTester tester) async {
      await tapControl(tester, 'start_study_button');

      await tapControl(tester, 'toggle_answer_button');
      await tapControl(tester, 'got_it_button');

      await tapControl(tester, 'toggle_answer_button');
      await tapControl(tester, 'still_learning_button');
    }

    testWidgets('Completed results are saved before pressing Done', (
      tester,
    ) async {
      await openDeck(tester);
      await completeMixedSession(tester);

      final progress = store.progressForDeck(
        userId: 'mock_user',
        deckId: 'deck_001',
      );

      expect(progress.length, 2);

      expect(
        store
            .progressForCard(
              userId: 'mock_user',
              deckId: 'deck_001',
              cardId: 'card_001',
            )!
            .lastResult,
        StudyResult.gotIt,
      );

      await tapControl(tester, 'finish_study_button');

      expect(find.byType(DeckDetailsScreen), findsOneWidget);

      expect(
        tester.widget<Text>(find.byKey(const ValueKey('progress_Got It'))).data,
        '1',
      );
    });

    testWidgets('Targeted review updates only Still Learning cards', (
      tester,
    ) async {
      await openDeck(tester);
      await completeMixedSession(tester);

      await tapControl(tester, 'finish_study_button');

      await tapControl(tester, 'review_still_learning_button');

      final screen = tester.widget<StudySessionScreen>(
        find.byType(StudySessionScreen),
      );

      expect(screen.session.totalCards, 1);
      expect(screen.session.currentCard!.id, 'card_002');

      await tapControl(tester, 'toggle_answer_button');
      await tapControl(tester, 'got_it_button');
      await tapControl(tester, 'finish_study_button');

      expect(
        store.cardsNeedingReview(userId: 'mock_user', deckId: 'deck_001'),
        isEmpty,
      );

      final reviewButton = tester.widget<OutlinedButton>(
        find.byKey(const ValueKey('review_still_learning_button')),
      );

      expect(reviewButton.onPressed, isNull);

      expect(
        store.progressForDeck(userId: 'mock_user', deckId: 'deck_001').length,
        2,
      );
    });

    testWidgets('Incomplete session does not save progress', (tester) async {
      await openDeck(tester);

      await tapControl(tester, 'start_study_button');

      await tapControl(tester, 'toggle_answer_button');
      await tapControl(tester, 'got_it_button');

      await tester.pageBack();
      await tester.pumpAndSettle();

      expect(
        store.progressForDeck(userId: 'mock_user', deckId: 'deck_001'),
        isEmpty,
      );
    });

    testWidgets('Study Again preserves previously saved progress', (
      tester,
    ) async {
      await openDeck(tester);
      await completeMixedSession(tester);

      await tapControl(tester, 'study_again_button');

      expect(
        store.progressForDeck(userId: 'mock_user', deckId: 'deck_001').length,
        2,
      );

      final screen = tester.widget<StudySessionScreen>(
        find.byType(StudySessionScreen),
      );

      expect(screen.session.reviewedCards, 0);
      expect(screen.session.isCompleted, isFalse);

      await tapControl(tester, 'toggle_answer_button');
      await tapControl(tester, 'still_learning_button');

      await tapControl(tester, 'toggle_answer_button');
      await tapControl(tester, 'got_it_button');

      expect(
        store
            .progressForCard(
              userId: 'mock_user',
              deckId: 'deck_001',
              cardId: 'card_001',
            )!
            .lastResult,
        StudyResult.stillLearning,
      );

      expect(
        store
            .progressForCard(
              userId: 'mock_user',
              deckId: 'deck_001',
              cardId: 'card_002',
            )!
            .lastResult,
        StudyResult.gotIt,
      );
    });
  });

  group('Swipe-to-Rate Flashcards', () {
    testWidgets(
      'swiping right on back rates Got It, swiping left rates Still Learning, and short drag springs back',
      (WidgetTester tester) async {
        await pumpStudyScreen(tester);

        // Flip card 1 to BACK.
        await tapControl(tester, 'toggle_answer_button');
        expect(session.isAnswerVisible, isTrue);

        final Finder cardFinder = find.byKey(const ValueKey('study_flashcard'));

        // Short drag (< 95px) reveals badge mid-drag then springs back without rating.
        final TestGesture shortDrag = await tester.startGesture(
          tester.getCenter(cardFinder),
        );
        await shortDrag.moveBy(const Offset(24, 0));
        await tester.pump();
        await shortDrag.moveBy(const Offset(36, 0));
        await tester.pump();
        expect(
          find.byKey(const ValueKey('swipe_got_it_badge')),
          findsOneWidget,
        );
        await shortDrag.up();
        await tester.pumpAndSettle();

        expect(session.reviewedCards, 0);
        expect(session.currentCardNumber, 1);

        // Swipe right past threshold (> 95px) rates card 1 Got It.
        await tester.drag(cardFinder, const Offset(140, 0));
        await tester.pumpAndSettle();

        expect(session.gotItCount, 1);
        expect(session.results['card_001'], StudyResult.gotIt);
        expect(session.currentCardNumber, 2);

        // Flip card 2 to BACK, then swipe left past threshold (< -95px) -> Still Learning.
        await tapControl(tester, 'toggle_answer_button');
        await tester.drag(cardFinder, const Offset(-140, 0));
        await tester.pumpAndSettle();

        expect(session.stillLearningCount, 1);
        expect(session.results['card_002'], StudyResult.stillLearning);
        expect(session.isCompleted, isTrue);
        expect(find.text('Session Complete!'), findsOneWidget);
      },
    );
  });

  group('Reactive Owli Mascot Animations', () {
    testWidgets(
      'CreateFlashcardScreen reacts to FRONT/BACK focus and Save & Add Another celebration hop',
      (WidgetTester tester) async {
        await configureViewport(tester);

        final List<FlashcardDraft> savedDrafts = <FlashcardDraft>[];
        await tester.pumpWidget(
          MaterialApp(
            home: CreateFlashcardScreen(
              deckTitle: 'Automata Theory',
              onSubmit: (FlashcardDraft draft) async {
                savedDrafts.add(draft);
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        final Finder auraFinder = find.byKey(
          const ValueKey('flashcard_owli_aura'),
        );
        final Finder tiltFinder = find.byKey(
          const ValueKey('flashcard_owli_focus_tilt'),
        );
        final Finder hopFinder = find.byKey(
          const ValueKey('flashcard_owli_hop_transform'),
        );

        // Initially unfocused: neutral tilt & transparent aura.
        expect(tester.widget<AnimatedRotation>(tiltFinder).turns, 0.0);
        final BoxDecoration initialDecoration =
            tester.widget<AnimatedContainer>(auraFinder).decoration!
                as BoxDecoration;
        expect(initialDecoration.color, Colors.transparent);

        // Focus FRONT (Question) field -> #7C2AE8 purple halo & -4° tilt.
        final Finder frontField = find.byType(TextFormField).at(0);
        final Finder backField = find.byType(TextFormField).at(1);

        await tester.tap(frontField);
        await tester.pumpAndSettle();

        expect(
          tester.widget<AnimatedRotation>(tiltFinder).turns,
          closeTo(-4.0 / 360.0, 0.0001),
        );
        final BoxDecoration frontDecoration =
            tester.widget<AnimatedContainer>(auraFinder).decoration!
                as BoxDecoration;
        expect(
          frontDecoration.color,
          const Color(0xFF7C2AE8).withValues(alpha: 0.24),
        );

        await tester.enterText(frontField, 'What is a DFA?');

        // Focus BACK (Answer) field -> #F59E0B warm gold halo & +4° tilt.
        await tester.tap(backField);
        await tester.pumpAndSettle();

        expect(
          tester.widget<AnimatedRotation>(tiltFinder).turns,
          closeTo(4.0 / 360.0, 0.0001),
        );
        final BoxDecoration backDecoration =
            tester.widget<AnimatedContainer>(auraFinder).decoration!
                as BoxDecoration;
        expect(
          backDecoration.color,
          const Color(0xFFF59E0B).withValues(alpha: 0.24),
        );

        await tester.enterText(backField, 'Deterministic Finite Automaton');

        // Tap "Save & Add Another" -> unfocuses, increments saved count, and triggers celebration hop.
        await tester.tap(
          find.byKey(const ValueKey('save_and_add_another_button')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 140));

        final Transform midHop = tester.widget<Transform>(hopFinder);
        expect(midHop.transform.getTranslation().y, lessThan(-2.0));

        await tester.pumpAndSettle();

        expect(savedDrafts.length, 1);
        expect(find.text('1 card added to Automata Theory'), findsOneWidget);
        expect(tester.widget<AnimatedRotation>(tiltFinder).turns, 0.0);
        final Transform settledHop = tester.widget<Transform>(hopFinder);
        expect(settledHop.transform.getTranslation().y, closeTo(0.0, 0.01));
      },
    );

    testWidgets(
      'StudySessionScreen Study Coach Owli reacts to flip, drag peek, Got It hop, and Still Learning nod',
      (WidgetTester tester) async {
        await configureViewport(tester);

        final DateTime now = DateTime(2026, 1, 1);
        final StudySessionController threeCardSession = StudySessionController(
          deckId: 'deck_coach',
          cards: <Flashcard>[
            Flashcard(
              id: 'c1',
              deckId: 'deck_coach',
              front: 'Question 1',
              back: 'Answer 1',
              createdAt: now,
              updatedAt: now,
            ),
            Flashcard(
              id: 'c2',
              deckId: 'deck_coach',
              front: 'Question 2',
              back: 'Answer 2',
              createdAt: now,
              updatedAt: now,
            ),
            Flashcard(
              id: 'c3',
              deckId: 'deck_coach',
              front: 'Question 3',
              back: 'Answer 3',
              createdAt: now,
              updatedAt: now,
            ),
          ],
        );

        await tester.pumpWidget(
          MaterialApp(
            home: StudySessionScreen(
              deckTitle: 'Coach Deck',
              session: threeCardSession,
            ),
          ),
        );
        await tester.pumpAndSettle();

        final OwliMascotBadge mascot = tester.widget<OwliMascotBadge>(
          find.byType(OwliMascotBadge),
        );
        expect(mascot.size, 76);
        expect(mascot.showOrbits, isTrue);

        final Finder dragAuraFinder = find.byKey(
          const ValueKey('study_owli_drag_aura'),
        );
        final Finder dragTiltFinder = find.byKey(
          const ValueKey('study_owli_drag_tilt'),
        );
        final Finder reactionTransformFinder = find.byKey(
          const ValueKey('study_owli_reaction_transform'),
        );
        final Finder ratingTiltFinder = find.byKey(
          const ValueKey('study_owli_rating_tilt'),
        );
        final Finder reactionScaleFinder = find.byKey(
          const ValueKey('study_owli_reaction_scale'),
        );

        // 1. Flip reaction pulse.
        await tester.tap(find.byKey(const ValueKey('toggle_answer_button')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 110));

        final Transform midFlipScale = tester.widget<Transform>(
          reactionScaleFinder,
        );
        expect(midFlipScale.transform.getMaxScaleOnAxis(), greaterThan(1.01));

        await tester.pumpAndSettle();
        expect(
          tester
              .widget<Transform>(reactionScaleFinder)
              .transform
              .getMaxScaleOnAxis(),
          closeTo(1.0, 0.01),
        );

        // 2. Horizontal drag peek right (Got It -> mint aura + positive tilt) and left (Still Learning -> gold aura + negative tilt).
        final Finder cardFinder = find.byKey(const ValueKey('study_flashcard'));
        final TestGesture rightDrag = await tester.startGesture(
          tester.getCenter(cardFinder),
        );
        await rightDrag.moveBy(const Offset(24, 0));
        await tester.pump();
        await rightDrag.moveBy(const Offset(36, 0));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));

        expect(
          tester.widget<AnimatedRotation>(dragTiltFinder).turns,
          greaterThan(0.0),
        );
        final BoxDecoration rightAura =
            tester.widget<AnimatedContainer>(dragAuraFinder).decoration!
                as BoxDecoration;
        expect(rightAura.color, AppColors.positiveMint.withValues(alpha: 0.24));
        await rightDrag.up();
        await tester.pumpAndSettle();

        final TestGesture leftDrag = await tester.startGesture(
          tester.getCenter(cardFinder),
        );
        await leftDrag.moveBy(const Offset(-24, 0));
        await tester.pump();
        await leftDrag.moveBy(const Offset(-36, 0));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 150));

        expect(
          tester.widget<AnimatedRotation>(dragTiltFinder).turns,
          lessThan(0.0),
        );
        final BoxDecoration leftAura =
            tester.widget<AnimatedContainer>(dragAuraFinder).decoration!
                as BoxDecoration;
        expect(leftAura.color, const Color(0xFFF59E0B).withValues(alpha: 0.24));
        await leftDrag.up();
        await tester.pumpAndSettle();

        // 3. Got It rating reaction: cheerful upward hop + scale pulse.
        await tester.tap(find.byKey(const ValueKey('got_it_button')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 130));

        expect(
          tester
              .widget<Transform>(reactionTransformFinder)
              .transform
              .getTranslation()
              .y,
          lessThan(-2.0),
        );
        expect(
          tester
              .widget<Transform>(reactionScaleFinder)
              .transform
              .getMaxScaleOnAxis(),
          greaterThan(1.02),
        );
        await tester.pumpAndSettle();

        // 4. Still Learning rating reaction: encouraging gentle head-tilt nod.
        await tapControl(tester, 'toggle_answer_button');
        await tester.tap(find.byKey(const ValueKey('still_learning_button')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 90));

        final Transform midNod = tester.widget<Transform>(ratingTiltFinder);
        expect(midNod.transform.entry(0, 1).abs(), greaterThan(0.01));

        await tester.pumpAndSettle();
        final Transform settledNod = tester.widget<Transform>(ratingTiltFinder);
        expect(settledNod.transform.entry(0, 1), closeTo(0.0, 0.001));
      },
    );
  });
}
