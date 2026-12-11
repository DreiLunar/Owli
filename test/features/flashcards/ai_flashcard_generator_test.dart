import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:owli/core/navigation/app_shell.dart';
import 'package:owli/core/navigation/quick_actions_sheet.dart';
import 'package:owli/core/theme/app_theme.dart';
import 'package:owli/core/widgets/owli_mascot_badge.dart';
import 'package:owli/features/flashcards/data/repositories/mock_study_repository.dart';
import 'package:owli/features/flashcards/data/services/mock_flashcard_generator_service.dart';
import 'package:owli/features/flashcards/domain/models/deck.dart';
import 'package:owli/features/flashcards/domain/models/flashcard.dart';
import 'package:owli/features/flashcards/domain/services/flashcard_generator_service.dart';
import 'package:owli/features/flashcards/presentation/screens/review_generated_cards_screen.dart';
import 'package:owli/features/notes/domain/models/note_item.dart';

class _SpyFlashcardGeneratorService implements FlashcardGeneratorService {
  _SpyFlashcardGeneratorService({
    this.failAttempts = 0,
    this.completer,
    List<GeneratedFlashcardDraft>? drafts,
  }) : _drafts =
           drafts ??
           const <GeneratedFlashcardDraft>[
             GeneratedFlashcardDraft(
               front: 'How does a DFA process input?',
               back:
                   'It reads one symbol at a time using a transition function.',
             ),
             GeneratedFlashcardDraft(
               front: 'What determines the next state in a DFA?',
               back: 'The current state and the input symbol.',
             ),
             GeneratedFlashcardDraft(
               front: 'Can a DFA have multiple transitions per symbol?',
               back: 'No, each state has exactly one transition per symbol.',
             ),
           ];

  int failAttempts;
  Completer<List<GeneratedFlashcardDraft>>? completer;
  final List<GeneratedFlashcardDraft> _drafts;

  int callCount = 0;
  String? lastNoteTitle;
  String? lastNoteBody;
  int? lastMaxCards;

  @override
  Future<List<GeneratedFlashcardDraft>> generateFromNote({
    required String noteTitle,
    required String noteBody,
    String? noteId,
    int? maxCards,
  }) async {
    callCount++;
    lastNoteTitle = noteTitle;
    lastNoteBody = noteBody;
    lastMaxCards = maxCards;

    if (completer != null) {
      return completer!.future;
    }

    if (failAttempts > 0) {
      failAttempts--;
      throw StateError('Simulated Owli AI failure');
    }

    return _drafts;
  }
}

void main() {
  group('MockFlashcardGeneratorService', () {
    testWidgets(
      'deterministically generates 3-6 crisp drafts from a note with zero test delay',
      (WidgetTester tester) async {
        const MockFlashcardGeneratorService service =
            MockFlashcardGeneratorService();

        final List<GeneratedFlashcardDraft> drafts = await service
            .generateFromNote(
              noteTitle: 'Linear Algebra Basics',
              noteBody:
                  'Vectors, matrices, and linear transformations: the basics for solving systems of equations. '
                  'An eigenvalue is a scalar associated with an eigenvector.',
            );

        expect(drafts.length, inInclusiveRange(3, 6));
        for (final GeneratedFlashcardDraft draft in drafts) {
          expect(draft.front.trim(), isNotEmpty);
          expect(draft.back.trim(), isNotEmpty);
        }
      },
    );

    testWidgets(
      'scales beyond 6 cards on rich notes in Auto mode and respects explicit higher maxCards',
      (WidgetTester tester) async {
        const MockFlashcardGeneratorService service =
            MockFlashcardGeneratorService();

        final String richNoteBody = List<String>.generate(
          16,
          (int index) =>
              'Concept ${index + 1}: explains fundamental mechanism #${index + 1} in cell biology.',
        ).join('\n');

        final List<GeneratedFlashcardDraft> autoDrafts = await service
            .generateFromNote(
              noteTitle: 'Cell Biology Comprehensive Notes',
              noteBody: richNoteBody,
            );
        expect(autoDrafts.length, 16);

        final List<GeneratedFlashcardDraft> cappedDrafts = await service
            .generateFromNote(
              noteTitle: 'Cell Biology Comprehensive Notes',
              noteBody: richNoteBody,
              maxCards: 15,
            );
        expect(cappedDrafts.length, 15);
      },
    );
  });

  group('Quick Actions & Owli AI flow', () {
    testWidgets(
      'selecting a saved note and tapping Generate Flashcards invokes service and opens ReviewGeneratedCardsScreen',
      (WidgetTester tester) async {
        final Completer<List<GeneratedFlashcardDraft>> pending =
            Completer<List<GeneratedFlashcardDraft>>();
        final _SpyFlashcardGeneratorService generator =
            _SpyFlashcardGeneratorService(completer: pending);
        final MockStudyRepository repository = MockStudyRepository(
          userId: 'ai_flow_user',
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: AppShell(
              studyRepository: repository,
              studySubjectId: 'automata',
              flashcardGeneratorService: generator,
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('quick_actions_button')));
        await tester.pumpAndSettle();

        expect(find.text('Quick Actions & Owli AI'), findsOneWidget);
        expect(find.text('Owli AI · Generate from Note'), findsOneWidget);

        // Button starts disabled before selecting a note.
        final FilledButton initialButton = tester.widget<FilledButton>(
          find.byKey(const ValueKey('ai_generate_flashcards_button')),
        );
        expect(initialButton.onPressed, isNull);

        // Select a saved note from NotesScreen.
        await tester.tap(find.byKey(const ValueKey('ai_note_selector')));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('ai_note_picker_menu')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const ValueKey('ai_note_option_note-1')));
        await tester.pumpAndSettle();

        expect(find.text('DFA Introduction'), findsWidgets);

        // Tap Generate Flashcards and verify loading state while awaiting service.
        await tester.tap(
          find.byKey(const ValueKey('ai_generate_flashcards_button')),
        );
        await tester.pump();

        expect(generator.callCount, 1);
        expect(generator.lastNoteTitle, 'DFA Introduction');
        expect(generator.lastMaxCards, isNull);
        expect(find.text('Owli is reading your note...'), findsOneWidget);

        // Resolve generation and verify navigation to ReviewGeneratedCardsScreen.
        pending.complete(const <GeneratedFlashcardDraft>[
          GeneratedFlashcardDraft(
            front: 'What is a DFA?',
            back: 'A deterministic finite automaton.',
          ),
          GeneratedFlashcardDraft(
            front: 'How does a DFA transition?',
            back: 'Using a deterministic transition function.',
          ),
          GeneratedFlashcardDraft(
            front: 'How many symbols does a DFA read at a time?',
            back: 'One input symbol at a time.',
          ),
        ]);
        await tester.pumpAndSettle();

        expect(find.byType(ReviewGeneratedCardsScreen), findsOneWidget);
        expect(find.text('Review AI Cards'), findsOneWidget);
        expect(find.text('Generated from DFA Introduction'), findsOneWidget);
        expect(find.text('3 cards ready'), findsOneWidget);
      },
    );

    testWidgets(
      'editing, deleting, adding cards, and tapping Save Deck persists deck and flashcards into MockStudyRepository',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(430, 932));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final _SpyFlashcardGeneratorService generator =
            _SpyFlashcardGeneratorService();
        final MockStudyRepository repository = MockStudyRepository(
          userId: 'ai_save_user',
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: AppShell(
              studyRepository: repository,
              studySubjectId: 'automata',
              flashcardGeneratorService: generator,
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Open Quick Actions -> select note -> Generate Flashcards.
        await tester.tap(find.byKey(const ValueKey('quick_actions_button')));
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('ai_note_selector')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('ai_note_option_note-1')));
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const ValueKey('ai_generate_flashcards_button')),
        );
        await tester.pumpAndSettle();

        expect(find.byType(ReviewGeneratedCardsScreen), findsOneWidget);

        // Edit Deck Title.
        await tester.enterText(
          find.byKey(const ValueKey('review_deck_title_field')),
          'DFA Essentials',
        );

        // Edit card 1's front and back.
        final Finder card0Front = find.byKey(
          const ValueKey('generated_card_front_0'),
        );
        await tester.ensureVisible(card0Front);
        await tester.enterText(card0Front, 'Define a DFA.');

        final Finder card0Back = find.byKey(
          const ValueKey('generated_card_back_0'),
        );
        await tester.ensureVisible(card0Back);
        await tester.enterText(
          card0Back,
          'A finite-state machine with deterministic transitions.',
        );

        // Delete card 2 (index 1) -> 2 cards remain.
        final Finder deleteCard1 = find.byKey(
          const ValueKey('delete_generated_card_1'),
        );
        await tester.ensureVisible(deleteCard1);
        await tester.tap(deleteCard1);
        await tester.pumpAndSettle();

        expect(find.text('2 cards ready'), findsOneWidget);

        // Add a manual card via + Add Card -> 3 cards total.
        final Finder addCardButton = find.byKey(
          const ValueKey('review_add_card_button'),
        );
        await tester.scrollUntilVisible(
          addCardButton,
          250,
          scrollable: find.byType(Scrollable).last,
        );
        await tester.tap(addCardButton);
        await tester.pumpAndSettle();

        expect(find.text('3 cards ready'), findsOneWidget);

        final Finder card2Front = find.byKey(
          const ValueKey('generated_card_front_2'),
        );
        await tester.scrollUntilVisible(
          card2Front,
          200,
          scrollable: find.byType(Scrollable).last,
        );
        await tester.enterText(card2Front, 'What is an accepting state?');

        final Finder card2Back = find.byKey(
          const ValueKey('generated_card_back_2'),
        );
        await tester.scrollUntilVisible(
          card2Back,
          200,
          scrollable: find.byType(Scrollable).last,
        );
        await tester.enterText(
          card2Back,
          'A final state indicating the input string is accepted.',
        );

        // Save Deck.
        await tester.tap(
          find.byKey(const ValueKey('save_generated_deck_button')),
        );
        await tester.pumpAndSettle();

        // SnackBar appears and AppShell switches to the Study tab.
        expect(find.text('AI deck saved with 3 flashcards!'), findsOneWidget);
        expect(find.text('Study Decks'), findsOneWidget);

        // Verify persisted deck and cards inside MockStudyRepository.
        final List<Deck> decks = await repository.fetchDecks();
        expect(decks, hasLength(1));
        expect(decks.single.title, 'DFA Essentials');
        expect(decks.single.subjectId, 'automata');

        final List<Flashcard> savedCards = await repository.fetchFlashcards(
          deckId: decks.single.id,
        );
        expect(savedCards, hasLength(3));
        expect(savedCards[0].front, 'Define a DFA.');
        expect(
          savedCards[0].back,
          'A finite-state machine with deterministic transitions.',
        );
        expect(
          savedCards[1].front,
          'Can a DFA have multiple transitions per symbol?',
        );
        expect(savedCards[2].front, 'What is an accepting state?');
        expect(
          savedCards[2].back,
          'A final state indicating the input string is accepted.',
        );
      },
    );

    testWidgets(
      'generation error shows inline Cosmic banner, preserves selected note, and allows retry',
      (WidgetTester tester) async {
        final _SpyFlashcardGeneratorService generator =
            _SpyFlashcardGeneratorService(failAttempts: 1);
        GeneratedFlashcardsResult? generatedResult;

        final List<NoteItem> notes = <NoteItem>[
          NoteItem(
            id: 'note-bio',
            subjectId: 'bio',
            title: 'Cell Respiration',
            body: 'Cellular respiration converts glucose into ATP.',
            updatedAt: DateTime(2026, 1, 1),
          ),
        ];

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: Scaffold(
              body: Center(
                child: QuickActionsSheet(
                  availableNotes: notes,
                  generatorService: generator,
                  onFlashcardsGenerated: (GeneratedFlashcardsResult result) {
                    generatedResult = result;
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Select the note.
        await tester.tap(find.byKey(const ValueKey('ai_note_selector')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('ai_note_option_note-bio')));
        await tester.pumpAndSettle();

        expect(find.text('Cell Respiration'), findsOneWidget);

        // First attempt fails -> inline error appears and note stays selected.
        await tester.tap(
          find.byKey(const ValueKey('ai_generate_flashcards_button')),
        );
        await tester.pumpAndSettle();

        expect(generator.callCount, 1);
        expect(
          find.byKey(const ValueKey('ai_generation_error')),
          findsOneWidget,
        );
        expect(find.text('Cell Respiration'), findsOneWidget);
        expect(generatedResult, isNull);

        // Retry succeeds without re-selecting the note.
        final Finder retryButton = find.byKey(
          const ValueKey('ai_generate_flashcards_button'),
        );
        await tester.ensureVisible(retryButton);
        await tester.tap(retryButton);
        await tester.pumpAndSettle();

        expect(generator.callCount, 2);
        expect(find.byKey(const ValueKey('ai_generation_error')), findsNothing);
        expect(generatedResult, isNotNull);
        expect(generatedResult!.sourceNote.id, 'note-bio');
        expect(generatedResult!.drafts, hasLength(3));
      },
    );

    testWidgets(
      'selecting an explicit card count chip (15) passes maxCards: 15 to generator',
      (WidgetTester tester) async {
        final _SpyFlashcardGeneratorService generator =
            _SpyFlashcardGeneratorService();
        GeneratedFlashcardsResult? generatedResult;

        final List<NoteItem> notes = <NoteItem>[
          NoteItem(
            id: 'note-os',
            subjectId: 'cs',
            title: 'Operating Systems',
            body: 'Processes, threads, scheduling, paging, and deadlocks.',
            updatedAt: DateTime(2026, 1, 1),
          ),
        ];

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: Scaffold(
              body: Center(
                child: QuickActionsSheet(
                  availableNotes: notes,
                  generatorService: generator,
                  onFlashcardsGenerated: (GeneratedFlashcardsResult result) {
                    generatedResult = result;
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byKey(const ValueKey('ai_note_selector')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('ai_note_option_note-os')));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('ai_card_count_auto')),
          findsOneWidget,
        );
        final Finder chip15 = find.byKey(const ValueKey('ai_card_count_15'));
        await tester.ensureVisible(chip15);
        await tester.tap(chip15);
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const ValueKey('ai_generate_flashcards_button')),
        );
        await tester.pumpAndSettle();

        expect(generator.callCount, 1);
        expect(generator.lastMaxCards, 15);
        expect(generatedResult, isNotNull);
      },
    );

    testWidgets(
      'ReviewGeneratedCardsScreen renders animated AI mascot stage and reacts to adding/deleting cards',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(430, 1200));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        final MockStudyRepository repository = MockStudyRepository(
          userId: 'ai_mascot_user',
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: ReviewGeneratedCardsScreen(
              sourceNoteTitle: 'Automata Notes',
              subjectId: 'automata',
              repository: repository,
              initialDrafts: const <GeneratedFlashcardDraft>[
                GeneratedFlashcardDraft(
                  front: 'What is a DFA?',
                  back: 'A deterministic finite automaton.',
                ),
                GeneratedFlashcardDraft(
                  front: 'What is an NFA?',
                  back: 'A nondeterministic finite automaton.',
                ),
              ],
            ),
          ),
        );

        // Entrance celebration animates mid-flight (520ms) then settles cleanly.
        await tester.pump(const Duration(milliseconds: 110));

        expect(
          find.byKey(const ValueKey('review_ai_mascot_stage')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('review_ai_mascot_aura')),
          findsOneWidget,
        );
        expect(find.byType(OwliMascotBadge), findsOneWidget);

        final Finder translateFinder = find.byKey(
          const ValueKey('review_ai_mascot_translate'),
        );
        final Finder rotateFinder = find.byKey(
          const ValueKey('review_ai_mascot_rotate'),
        );
        final Finder scaleFinder = find.byKey(
          const ValueKey('review_ai_mascot_scale'),
        );

        // Proud nod active during entrance celebration.
        expect(
          tester.widget<Transform>(rotateFinder).transform.entry(0, 1).abs(),
          greaterThan(0.01),
        );

        await tester.pumpAndSettle();

        // Settled back to neutral after entrance.
        expect(
          tester
              .widget<Transform>(translateFinder)
              .transform
              .getTranslation()
              .y,
          closeTo(0.0, 0.01),
        );
        expect(
          tester.widget<Transform>(rotateFinder).transform.entry(0, 1),
          closeTo(0.0, 0.001),
        );
        expect(
          tester.widget<Transform>(scaleFinder).transform.getMaxScaleOnAxis(),
          closeTo(1.0, 0.01),
        );

        // 1. Tapping "+ Add Card" triggers excited upward bounce + scale pulse.
        final Finder addCardButton = find.byKey(
          const ValueKey('review_add_card_button'),
        );
        await tester.ensureVisible(addCardButton);
        await tester.tap(addCardButton);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 90));

        expect(
          tester
              .widget<Transform>(translateFinder)
              .transform
              .getTranslation()
              .y,
          lessThan(-2.0),
        );
        expect(
          tester.widget<Transform>(scaleFinder).transform.getMaxScaleOnAxis(),
          greaterThan(1.02),
        );

        await tester.pumpAndSettle();
        expect(find.text('3 cards ready'), findsOneWidget);
        expect(
          tester
              .widget<Transform>(translateFinder)
              .transform
              .getTranslation()
              .y,
          closeTo(0.0, 0.01),
        );

        // 2. Deleting a card triggers quick curious head-tilt (-6°).
        final Finder deleteFirstCard = find.byKey(
          const ValueKey('delete_generated_card_0'),
        );
        await tester.ensureVisible(deleteFirstCard);
        await tester.tap(deleteFirstCard);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 85));

        expect(
          tester.widget<Transform>(rotateFinder).transform.entry(0, 1).abs(),
          greaterThan(0.01),
        );

        await tester.pumpAndSettle();
        expect(find.text('2 cards ready'), findsOneWidget);
        expect(
          tester.widget<Transform>(rotateFinder).transform.entry(0, 1),
          closeTo(0.0, 0.001),
        );
      },
    );
  });
}
