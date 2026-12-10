import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:owli/core/navigation/app_shell.dart';
import 'package:owli/core/theme/app_theme.dart';
import 'package:owli/features/flashcards/data/repositories/mock_study_repository.dart';
import 'package:owli/features/flashcards/data/services/local_ai_study_service.dart';
import 'package:owli/features/flashcards/data/services/mock_flashcard_generator_service.dart';
import 'package:owli/features/flashcards/data/services/process_text_capture_service.dart';
import 'package:owli/features/flashcards/domain/models/deck.dart';
import 'package:owli/features/flashcards/domain/models/flashcard.dart';
import 'package:owli/features/flashcards/domain/services/pomodoro_timer_controller.dart';
import 'package:owli/features/flashcards/presentation/screens/ai_study_screen.dart';
import 'package:owli/features/flashcards/presentation/screens/review_generated_cards_screen.dart';
import 'package:owli/features/flashcards/presentation/widgets/process_text_flashcard_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_study_fixtures.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    ProcessTextCaptureService.instance.resetForTest();
  });

  tearDown(() {
    ProcessTextCaptureService.instance.resetForTest();
    PomodoroTimerController.instance.resetForTest();
  });

  Widget buildApp({required MockStudyRepository repository}) {
    return MaterialApp(
      theme: AppTheme.light,
      home: AppShell(
        studyRepository: repository,
        studySubjectId: 'subject-bio',
        flashcardGeneratorService: const MockFlashcardGeneratorService(
          simulatedDelay: Duration.zero,
        ),
        aiStudyService: const LocalAiStudyService(),
      ),
    );
  }

  group('Android PROCESS_TEXT Highlight-to-Flashcard capture', () {
    testWidgets(
      'simulateIncomingText opens ProcessTextFlashcardSheet once with captured snippet pre-filled in Back',
      (WidgetTester tester) async {
        final MockStudyRepository repository = MockStudyRepository();

        await tester.binding.setSurfaceSize(const Size(430, 960));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(buildApp(repository: repository));
        await tester.pumpAndSettle();

        const String excerpt =
            'Mitochondria generate most of the cell supply of ATP through oxidative phosphorylation.';
        ProcessTextCaptureService.instance.simulateIncomingText(excerpt);
        await tester.pumpAndSettle();

        expect(find.byType(ProcessTextFlashcardSheet), findsOneWidget);
        expect(
          find.byKey(const ValueKey('process_text_excerpt_preview')),
          findsOneWidget,
        );
        expect(find.text('Add highlight to Owli'), findsOneWidget);

        final TextField backField = tester.widget<TextField>(
          find.byKey(const ValueKey('process_text_back_field')),
        );
        expect(backField.controller?.text, excerpt);

        // Sending a second highlight while the sheet is already open must not
        // stack a duplicate sheet on top.
        ProcessTextCaptureService.instance.simulateIncomingText(
          'Another highlight while open',
        );
        await tester.pumpAndSettle();
        expect(find.byType(ProcessTextFlashcardSheet), findsOneWidget);
      },
    );

    testWidgets(
      'swapping Front/Back and saving a single card persists to the selected deck',
      (WidgetTester tester) async {
        final MockStudyRepository repository = createTestStudyRepository();
        final List<Deck> initialDecks = await repository.fetchDecks();
        final Deck targetDeck = initialDecks.first;
        final int beforeCount = (await repository.fetchFlashcards(
          deckId: targetDeck.id,
        )).length;

        await tester.binding.setSurfaceSize(const Size(430, 960));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(buildApp(repository: repository));
        await tester.pumpAndSettle();

        const String excerpt = 'ATP Synthase';
        ProcessTextCaptureService.instance.simulateIncomingText(excerpt);
        await tester.pumpAndSettle();

        // Tap 1-tap swap so the captured term moves from Back to Front.
        await tester.tap(
          find.byKey(const ValueKey('process_text_swap_button')),
        );
        await tester.pumpAndSettle();

        final TextField frontAfterSwap = tester.widget<TextField>(
          find.byKey(const ValueKey('process_text_front_field')),
        );
        final TextField backAfterSwap = tester.widget<TextField>(
          find.byKey(const ValueKey('process_text_back_field')),
        );
        expect(frontAfterSwap.controller?.text, excerpt);
        expect(backAfterSwap.controller?.text, isEmpty);

        const String answerText =
            'Enzyme complex that produces ATP from ADP and inorganic phosphate.';
        await tester.enterText(
          find.byKey(const ValueKey('process_text_back_field')),
          answerText,
        );
        await tester.pumpAndSettle();

        final Finder saveButton = find.byKey(
          const ValueKey('process_text_save_card_button'),
        );
        await tester.ensureVisible(saveButton);
        await tester.tap(saveButton);
        await tester.pumpAndSettle();

        expect(find.byType(ProcessTextFlashcardSheet), findsNothing);
        expect(
          find.text('Saved flashcard to "${targetDeck.title}"!'),
          findsOneWidget,
        );

        final List<Flashcard> cardsAfter = await repository.fetchFlashcards(
          deckId: targetDeck.id,
        );
        expect(cardsAfter.length, beforeCount + 1);
        expect(
          cardsAfter.any(
            (Flashcard card) =>
                card.front == excerpt && card.back == answerText,
          ),
          isTrue,
        );
      },
    );

    testWidgets(
      'launching Generate AI Flashcards opens ReviewGeneratedCardsScreen',
      (WidgetTester tester) async {
        final MockStudyRepository repository = MockStudyRepository();

        await tester.binding.setSurfaceSize(const Size(430, 960));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(buildApp(repository: repository));
        await tester.pumpAndSettle();

        ProcessTextCaptureService.instance.simulateIncomingText(
          'Photosynthesis: converts light energy into chemical energy stored in glucose. '
          'Chlorophyll absorbs blue and red wavelengths in plant chloroplasts.',
        );
        await tester.pumpAndSettle();

        final Finder generateButton = find.byKey(
          const ValueKey('process_text_generate_ai_button'),
        );
        await tester.ensureVisible(generateButton);
        await tester.tap(generateButton);
        await tester.pumpAndSettle();

        expect(find.byType(ProcessTextFlashcardSheet), findsNothing);
        expect(find.byType(ReviewGeneratedCardsScreen), findsOneWidget);
      },
    );

    testWidgets(
      'launching Study with Owli AI opens AiStudyScreen with captured excerpt',
      (WidgetTester tester) async {
        final MockStudyRepository repository = MockStudyRepository();

        await tester.binding.setSurfaceSize(const Size(430, 960));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(buildApp(repository: repository));
        await tester.pumpAndSettle();

        const String excerpt =
            'Osmosis is the passive movement of water molecules across a selectively permeable membrane.';
        ProcessTextCaptureService.instance.simulateIncomingText(excerpt);
        await tester.pumpAndSettle();

        final Finder studyAiButton = find.byKey(
          const ValueKey('process_text_study_ai_button'),
        );
        await tester.ensureVisible(studyAiButton);
        await tester.tap(studyAiButton);
        await tester.pumpAndSettle();

        expect(find.byType(ProcessTextFlashcardSheet), findsNothing);
        expect(find.byType(AiStudyScreen), findsOneWidget);
      },
    );

    testWidgets(
      'cold-start buffered highlight opens sheet automatically after AppShell mounts',
      (WidgetTester tester) async {
        final MockStudyRepository repository = MockStudyRepository();

        // Simulate a highlight arriving before AppShell attaches its listener.
        ProcessTextCaptureService.instance.simulateIncomingText(
          'Cold-start captured definition of mitosis.',
        );

        await tester.pumpWidget(buildApp(repository: repository));
        await tester.pumpAndSettle();

        expect(find.byType(ProcessTextFlashcardSheet), findsOneWidget);
        expect(
          find.text('Cold-start captured definition of mitosis.'),
          findsAtLeastNWidgets(1),
        );
      },
    );

    testWidgets(
      'creating a new deck from the sheet saves the card to the newly created deck',
      (WidgetTester tester) async {
        final MockStudyRepository repository = MockStudyRepository();

        await tester.binding.setSurfaceSize(const Size(430, 960));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(buildApp(repository: repository));
        await tester.pumpAndSettle();

        const String excerpt =
            'Ribosomes translate messenger RNA into polypeptide chains.';
        ProcessTextCaptureService.instance.simulateIncomingText(excerpt);
        await tester.pumpAndSettle();

        await tester.enterText(
          find.byKey(const ValueKey('process_text_front_field')),
          'What do ribosomes do?',
        );
        await tester.pumpAndSettle();

        final Finder dropdown = find.byKey(
          const ValueKey('process_text_deck_dropdown'),
        );
        await tester.ensureVisible(dropdown);
        await tester.tap(dropdown);
        await tester.pumpAndSettle();

        await tester.tap(find.text('+ Create new deck').last);
        await tester.pumpAndSettle();

        final Finder newDeckField = find.byKey(
          const ValueKey('process_text_new_deck_field'),
        );
        expect(newDeckField, findsOneWidget);
        await tester.enterText(newDeckField, 'Cell Biology Highlights');
        await tester.pumpAndSettle();

        final Finder saveButton = find.byKey(
          const ValueKey('process_text_save_card_button'),
        );
        await tester.ensureVisible(saveButton);
        await tester.tap(saveButton);
        await tester.pumpAndSettle();

        expect(find.byType(ProcessTextFlashcardSheet), findsNothing);
        expect(
          find.text('Created "Cell Biology Highlights" and saved flashcard!'),
          findsOneWidget,
        );

        final List<Deck> decksAfter = await repository.fetchDecks();
        final Deck newDeck = decksAfter.firstWhere(
          (Deck d) => d.title == 'Cell Biology Highlights',
        );
        final List<Flashcard> cards = await repository.fetchFlashcards(
          deckId: newDeck.id,
        );
        expect(cards.length, 1);
        expect(cards.first.front, 'What do ribosomes do?');
        expect(cards.first.back, excerpt);
      },
    );
  });
}
