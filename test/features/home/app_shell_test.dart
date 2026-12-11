import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:owli/core/navigation/app_shell.dart';
import 'package:owli/core/theme/app_theme.dart';
import 'package:owli/features/flashcards/data/mock/mock_study_store.dart';
import 'package:owli/features/flashcards/data/repositories/mock_study_repository.dart';
import 'package:owli/features/flashcards/domain/models/study_goal.dart';
import 'package:owli/features/flashcards/domain/models/study_insights.dart';
import 'package:owli/features/flashcards/domain/models/study_progress.dart';
import 'package:owli/features/flashcards/domain/models/study_streak.dart';
import 'package:owli/features/home/presentation/screens/home_screen.dart';

class _FailingSecondaryStatsRepository extends MockStudyRepository {
  _FailingSecondaryStatsRepository({super.store})
    : super(userId: 'integration_user');

  @override
  Future<StudyStreak> fetchStudyStreak() async {
    throw StateError('Simulated permission-denied on studyDays');
  }

  @override
  Future<StudyGoal> fetchStudyGoal() async {
    throw StateError('Simulated permission-denied on studySettings');
  }

  @override
  Future<StudyInsights> fetchStudyInsights() async {
    throw StateError('Simulated permission-denied on studyInsights');
  }
}

void main() {
  testWidgets('AppShell renders 4 tabs and switches between screens', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        darkTheme: AppTheme.dark,
        home: const AppShell(),
      ),
    );

    expect(find.text('Home'), findsOneWidget);
    expect(find.text('Notes'), findsWidgets);
    expect(find.text('Study'), findsWidgets);
    expect(find.text('Account'), findsOneWidget);

    expect(
      find.text('${timeOfDayGreeting(DateTime.now().hour)},'),
      findsOneWidget,
    );

    expect(find.text('Continue Studying'), findsOneWidget);

    await tester.tap(find.text('Notes').last);
    await tester.pumpAndSettle();

    expect(find.text('Your Little\nLibrary'), findsOneWidget);

    await tester.tap(find.text('Study').last);
    await tester.pumpAndSettle();

    expect(find.text('Study Decks'), findsOneWidget);

    await tester.tap(find.text('Account').last);
    await tester.pumpAndSettle();

    expect(find.text('Sign Out'), findsOneWidget);
  });

  test('AppTheme builds light and dark color schemes', () {
    expect(AppTheme.light.colorScheme.brightness, Brightness.light);

    expect(AppTheme.dark.colorScheme.brightness, Brightness.dark);
  });

  testWidgets('Study tab uses the injected repository', (
    WidgetTester tester,
  ) async {
    final repository = MockStudyRepository(userId: 'integration_user');

    await tester.binding.setSurfaceSize(const Size(800, 1200));

    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: AppShell(
          initialIndex: 2,
          studyRepository: repository,
          studySubjectId: 'general',
        ),
      ),
    );

    await tester.pumpAndSettle();

    expect(find.textContaining('0 Decks'), findsOneWidget);

    expect(find.text('No decks yet'), findsOneWidget);

    expect(find.text('Automata Theory'), findsNothing);
  });

  testWidgets(
    'Completing a flashcard study session syncs mastery, progress ring, and streak to Home Dashboard',
    (WidgetTester tester) async {
      final MockStudyStore store = MockStudyStore();
      final deck = store.createDeck(
        title: 'Cell Biology',
        description: 'Key organelles and processes',
        ownerId: 'integration_user',
        subjectId: 'general',
      );
      for (int i = 1; i <= 8; i++) {
        store.createFlashcard(
          deckId: deck.id,
          front: 'Question $i',
          back: 'Answer $i',
        );
      }
      final repository = MockStudyRepository(
        store: store,
        userId: 'integration_user',
      );

      await tester.binding.setSurfaceSize(const Size(800, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: AppShell(
            initialIndex: 0,
            studyRepository: repository,
            studySubjectId: 'general',
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Initially 0 / 8 cards mastered (0%).
      expect(find.text('0 / 8 Cards mastered'), findsOneWidget);
      expect(find.text('0%'), findsOneWidget);
      expect(find.text('🔥 Start streak'), findsOneWidget);

      // Navigate to Study tab -> open Cell Biology -> Start Study.
      await tester.tap(find.text('Study').last);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Cell Biology').last);
      await tester.pumpAndSettle();

      final startStudy = find.byKey(const ValueKey('start_study_button'));
      await tester.ensureVisible(startStudy);
      await tester.tap(startStudy);
      await tester.pumpAndSettle();

      // Mark 6 cards "Got It" and 2 cards "Still Learning" across an 8-card deck.
      for (int i = 0; i < 8; i++) {
        final toggle = find.byKey(const ValueKey('toggle_answer_button'));
        await tester.ensureVisible(toggle);
        await tester.tap(toggle);
        await tester.pumpAndSettle();

        final ratingButton = find.byKey(
          ValueKey(i < 6 ? 'got_it_button' : 'still_learning_button'),
        );
        await tester.ensureVisible(ratingButton);
        await tester.tap(ratingButton);
        await tester.pumpAndSettle();
      }

      // Close session summary -> back to Deck Details -> back to Study tab -> Home.
      final finishButton = find.byKey(const ValueKey('finish_study_button'));
      await tester.ensureVisible(finishButton);
      await tester.tap(finishButton);
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Home'));
      await tester.pumpAndSettle();

      // 6 / 8 = 75% mastered and 1-day streak reflected immediately on Home.
      expect(find.text('6 / 8 Cards mastered'), findsOneWidget);
      expect(find.text('75%'), findsOneWidget);
      expect(find.text('🔥 1d streak'), findsOneWidget);
    },
  );

  testWidgets(
    'Home Dashboard still reflects flashcard mastery and fallback streak when studyDays/goal queries fail',
    (WidgetTester tester) async {
      final MockStudyStore store = MockStudyStore();
      final deck = store.createDeck(
        title: 'Organic Chemistry',
        ownerId: 'integration_user',
        subjectId: 'general',
      );
      final cards = List.generate(
        12,
        (int i) => store.createFlashcard(
          deckId: deck.id,
          front: 'Reaction ${i + 1}',
          back: 'Mechanism ${i + 1}',
        ),
      );
      store.saveSessionResults(
        userId: 'integration_user',
        deckId: deck.id,
        results: <String, StudyResult>{
          for (int i = 0; i < 9; i++) cards[i].id: StudyResult.gotIt,
          for (int i = 9; i < 12; i++) cards[i].id: StudyResult.stillLearning,
        },
      );

      final repository = _FailingSecondaryStatsRepository(store: store);

      await tester.binding.setSurfaceSize(const Size(800, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: AppShell(
            initialIndex: 0,
            studyRepository: repository,
            studySubjectId: 'general',
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Even though streak/goal/insights throw, primary mastery (9/12 = 75%)
      // and fallback streak derived from progress timestamps render properly.
      expect(find.text('9 / 12 Cards mastered'), findsOneWidget);
      expect(find.text('75%'), findsOneWidget);
      expect(find.text('🔥 1d streak'), findsOneWidget);
      expect(find.text('Organic Chemistry'), findsWidgets);
    },
  );

  test('StudyStreak computes todayFocusMinutes and todayCardsReviewed', () {
    final DateTime now = DateTime(2026, 12, 11, 14, 0);
    final StudyStreak streak = StudyStreak.fromDailyActivities(
      <Map<String, Object?>>[
        <String, Object?>{
          'dayKey': '20261210',
          'cardsReviewed': 10,
          'focusMinutes': 25,
        },
        <String, Object?>{
          'dayKey': '20261211',
          'cardsReviewed': 14,
          'focusMinutes': 30,
        },
      ],
      now: now,
    );

    expect(streak.currentDays, 2);
    expect(streak.todayCardsReviewed, 14);
    expect(streak.todayFocusMinutes, 30);
    expect(streak.weeklyFocusMinutes, 55);
  });
}
