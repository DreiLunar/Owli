import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:owli/core/theme/app_colors.dart';
import 'package:owli/core/theme/app_theme.dart';
import 'package:owli/features/flashcards/data/repositories/mock_study_repository.dart';
import 'package:owli/features/flashcards/data/services/study_bubble_service.dart';
import 'package:owli/features/flashcards/domain/models/deck.dart';
import 'package:owli/features/flashcards/domain/models/flashcard.dart';
import 'package:owli/features/flashcards/domain/models/study_progress.dart';
import 'package:owli/features/flashcards/domain/services/pomodoro_timer_controller.dart';
import 'package:owli/features/flashcards/presentation/screens/study_bubble_screen.dart';
import 'package:owli/features/flashcards/presentation/screens/study_tools_screen.dart';
import 'package:owli/features/flashcards/presentation/widgets/watched_app_brand_icon.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'test_study_fixtures.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    StudyBubbleService.instance.resetForTest();
  });

  tearDown(() {
    StudyBubbleService.instance.resetForTest();
    PomodoroTimerController.instance.resetForTest();
  });

  group('StudyBubbleScreen & Doomscroll Shield', () {
    testWidgets(
      'renders permissions checklist, bubble toggle, synced count, and Doomscroll Shield controls cleanly',
      (WidgetTester tester) async {
        final MockStudyRepository repository = MockStudyRepository();

        await tester.binding.setSurfaceSize(const Size(430, 960));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: StudyBubbleScreen(repository: repository),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Study Bubble'), findsOneWidget);
        expect(find.text('Permissions checklist'), findsOneWidget);
        expect(find.text('Display over other apps'), findsOneWidget);
        expect(find.text('Usage access'), findsOneWidget);
        expect(find.text('Notifications'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('bubble_grant_overlay_button')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('bubble_grant_usage_button')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('bubble_grant_notifications_button')),
          findsOneWidget,
        );

        expect(find.text('Floating Study Bubble'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('bubble_active_switch')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('bubble_synced_cards_count')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('bubble_sync_cards_button')),
          findsOneWidget,
        );

        final Finder shieldCard = find.text('Doomscroll Shield');
        await tester.scrollUntilVisible(
          shieldCard,
          250,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();

        expect(shieldCard, findsOneWidget);
        expect(
          find.byKey(const ValueKey('shield_enabled_switch')),
          findsOneWidget,
        );
        expect(find.text('TikTok'), findsOneWidget);
        expect(find.text('Instagram'), findsOneWidget);
        expect(find.text('YouTube'), findsOneWidget);
        expect(find.text('Facebook'), findsOneWidget);
        expect(find.text('X'), findsOneWidget);
        expect(find.text('Reddit'), findsOneWidget);

        // Verify all 6 Watched apps use crisp vector WatchedAppBrandIcon
        // badges with selection-adaptive colors (white selected, deepPlum unselected).
        expect(
          find.byType(WatchedAppBrandIcon),
          findsNWidgets(DoomscrollShieldConfig.defaultApps.length),
        );
        final WatchedAppBrandIcon tiktokIcon = tester
            .widget<WatchedAppBrandIcon>(
              find.descendant(
                of: find.byKey(
                  const ValueKey('shield_app_com.zhiliaoapp.musically'),
                ),
                matching: find.byType(WatchedAppBrandIcon),
              ),
            );
        expect(tiktokIcon.brand, WatchedAppBrand.tiktok);
        expect(tiktokIcon.selected, isTrue);
        expect(tiktokIcon.color, Colors.white);

        final WatchedAppBrandIcon redditIcon = tester
            .widget<WatchedAppBrandIcon>(
              find.descendant(
                of: find.byKey(
                  const ValueKey('shield_app_com.reddit.frontpage'),
                ),
                matching: find.byType(WatchedAppBrandIcon),
              ),
            );
        expect(redditIcon.brand, WatchedAppBrand.reddit);
        expect(redditIcon.selected, isFalse);
        expect(redditIcon.color, AppColors.deepPlum);

        final Finder previewButton = find.byKey(
          const ValueKey('shield_preview_nudge_button'),
        );
        await tester.scrollUntilVisible(
          previewButton,
          250,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();

        expect(find.text('1m'), findsOneWidget);
        expect(find.text('5m'), findsOneWidget);
        expect(find.text('15m'), findsOneWidget);
        expect(find.text('20m'), findsOneWidget);
        expect(find.text('30m'), findsOneWidget);
        expect(previewButton, findsOneWidget);
      },
    );

    testWidgets(
      'toggling shield, watched apps, and threshold persists via SharedPreferences',
      (WidgetTester tester) async {
        final MockStudyRepository repository = MockStudyRepository();

        await tester.binding.setSurfaceSize(const Size(430, 960));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: StudyBubbleScreen(repository: repository),
          ),
        );
        await tester.pumpAndSettle();

        final Finder shieldSwitch = find.byKey(
          const ValueKey('shield_enabled_switch'),
        );
        await tester.scrollUntilVisible(
          shieldSwitch,
          250,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();

        // Enable Doomscroll Shield
        await tester.tap(shieldSwitch);
        await tester.pumpAndSettle();

        // Toggle Reddit ON and TikTok OFF
        final Finder redditChip = find.byKey(
          const ValueKey('shield_app_com.reddit.frontpage'),
        );
        final Finder tiktokChip = find.byKey(
          const ValueKey('shield_app_com.zhiliaoapp.musically'),
        );
        await tester.scrollUntilVisible(
          redditChip,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(redditChip);
        await tester.pumpAndSettle();
        await tester.tap(tiktokChip);
        await tester.pumpAndSettle();

        // Select 20m threshold
        final Finder threshold20 = find.byKey(
          const ValueKey('shield_threshold_20'),
        );
        await tester.scrollUntilVisible(
          threshold20,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(threshold20);
        await tester.pumpAndSettle();

        final DoomscrollShieldConfig persisted = await StudyBubbleService
            .instance
            .loadShieldConfig();
        expect(persisted.enabled, isTrue);
        expect(persisted.thresholdMinutes, 20);
        expect(persisted.watchedPackages, contains('com.reddit.frontpage'));
        expect(
          persisted.watchedPackages,
          isNot(contains('com.zhiliaoapp.musically')),
        );
        expect(persisted.watchedPackages, contains('com.instagram.android'));
      },
    );

    testWidgets(
      'opening StudyBubbleScreen from StudyToolsScreen navigates cleanly',
      (WidgetTester tester) async {
        final MockStudyRepository repository = MockStudyRepository();

        await tester.binding.setSurfaceSize(const Size(430, 960));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: StudyToolsScreen(repository: repository),
          ),
        );
        await tester.pumpAndSettle();

        final Finder openBubbleButton = find.byKey(
          const ValueKey('study_tools_open_bubble_button'),
        );
        await tester.scrollUntilVisible(
          openBubbleButton,
          250,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();

        expect(openBubbleButton, findsOneWidget);
        await tester.tap(openBubbleButton);
        await tester.pumpAndSettle();

        expect(find.byType(StudyBubbleScreen), findsOneWidget);
        expect(find.text('Permissions checklist'), findsOneWidget);
      },
    );

    testWidgets(
      'flushPendingRatings saves queued overlay card ratings back into StudyRepository',
      (WidgetTester tester) async {
        final MockStudyRepository repository = createTestStudyRepository();
        final List<Deck> decks = await repository.fetchDecks();
        final Deck deck = decks.first;
        final List<Flashcard> cards = await repository.fetchFlashcards(
          deckId: deck.id,
        );
        expect(cards, isNotEmpty);

        const MethodChannel channel = MethodChannel(
          StudyBubbleService.channelName,
        );
        StudyBubbleService.instance.allowChannelInTests = true;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (MethodCall call) async {
              if (call.method == 'consumePendingRatings') {
                return jsonEncode(<Map<String, Object>>[
                  <String, Object>{
                    'deckId': deck.id,
                    'cardId': cards.first.id,
                    'result': 'gotIt',
                  },
                ]);
              }
              return null;
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(channel, null);
        });

        final int flushed = await StudyBubbleService.instance
            .flushPendingRatings(repository);
        expect(flushed, 1);

        final List<StudyProgress> progress = await repository.fetchProgress(
          deckId: deck.id,
        );
        final StudyProgress saved = progress.firstWhere(
          (StudyProgress p) => p.cardId == cards.first.id,
        );
        expect(saved.lastResult, StudyResult.gotIt);
      },
    );

    testWidgets(
      'syncPomodoroState sends expected payload over study_bubble channel on direct call and timer transitions',
      (WidgetTester tester) async {
        const MethodChannel channel = MethodChannel(
          StudyBubbleService.channelName,
        );
        final List<Map<Object?, Object?>> recordedPayloads =
            <Map<Object?, Object?>>[];

        StudyBubbleService.instance.allowChannelInTests = true;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (MethodCall call) async {
              if (call.method == 'syncPomodoroState') {
                recordedPayloads.add(
                  Map<Object?, Object?>.from(
                    call.arguments as Map<Object?, Object?>,
                  ),
                );
                return true;
              }
              return null;
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(channel, null);
        });

        await StudyBubbleService.instance.syncPomodoroState(
          isActive: true,
          isRunning: true,
          isBreak: false,
          remainingSeconds: 1455,
          totalSeconds: 1500,
          endTimeMs: 1735000000000,
        );

        expect(recordedPayloads, hasLength(1));
        expect(recordedPayloads.first, <Object?, Object?>{
          'isActive': true,
          'isRunning': true,
          'isBreak': false,
          'remainingSeconds': 1455,
          'totalSeconds': 1500,
          'endTimeMs': 1735000000000,
        });

        recordedPayloads.clear();

        // Transition-only sync via PomodoroTimerController (zero per-second traffic)
        final PomodoroTimerController timer = PomodoroTimerController.instance;
        timer.start(focusMinutes: 25, isBreak: false);
        await tester.pump();

        expect(recordedPayloads, hasLength(1));
        expect(recordedPayloads.last['isActive'], isTrue);
        expect(recordedPayloads.last['isRunning'], isTrue);
        expect(recordedPayloads.last['isBreak'], isFalse);
        expect(recordedPayloads.last['totalSeconds'], 1500);
        expect(recordedPayloads.last['endTimeMs'], isA<int>());

        // Wait 3 seconds — ticking should NOT send extra channel calls.
        await tester.pump(const Duration(seconds: 3));
        expect(recordedPayloads, hasLength(1));

        // Pause sends paused snapshot with null endTimeMs.
        timer.pause();
        await tester.pump();
        expect(recordedPayloads, hasLength(2));
        expect(recordedPayloads.last['isActive'], isTrue);
        expect(recordedPayloads.last['isRunning'], isFalse);
        expect(recordedPayloads.last['endTimeMs'], isNull);

        // Reset sends idle snapshot.
        timer.reset();
        await tester.pump();
        expect(recordedPayloads, hasLength(3));
        expect(recordedPayloads.last['isActive'], isFalse);
        expect(recordedPayloads.last['isRunning'], isFalse);
        expect(recordedPayloads.last['endTimeMs'], isNull);
      },
    );

    testWidgets(
      'reconcilePomodoroFromNative updates PomodoroTimerController without echoing back to Android',
      (WidgetTester tester) async {
        const MethodChannel channel = MethodChannel(
          StudyBubbleService.channelName,
        );
        int echoSyncCalls = 0;
        Map<String, Object?>? pendingSnapshot = <String, Object?>{
          'isActive': true,
          'isRunning': true,
          'isBreak': false,
          'remainingSeconds': 1200,
          'totalSeconds': 1500,
          'endTimeMs': DateTime.now()
              .add(const Duration(seconds: 1200))
              .millisecondsSinceEpoch,
        };

        StudyBubbleService.instance.allowChannelInTests = true;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (MethodCall call) async {
              if (call.method == 'consumePendingPomodoroState') {
                final Map<String, Object?>? snapshot = pendingSnapshot;
                pendingSnapshot = null;
                return snapshot;
              }
              if (call.method == 'syncPomodoroState') {
                echoSyncCalls++;
                return true;
              }
              return null;
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(channel, null);
          PomodoroTimerController.instance.resetForTest();
        });

        final bool appliedRunning = await StudyBubbleService.instance
            .reconcilePomodoroFromNative();
        expect(appliedRunning, isTrue);

        final PomodoroTimerController timer = PomodoroTimerController.instance;
        expect(timer.isActive, isTrue);
        expect(timer.isRunning, isTrue);
        expect(timer.isPaused, isFalse);
        expect(timer.isBreak, isFalse);
        expect(timer.totalSeconds, 1500);
        expect(timer.remainingSeconds, inInclusiveRange(1198, 1200));
        expect(echoSyncCalls, 0);

        // Consuming again when nothing is pending returns false cleanly.
        expect(
          await StudyBubbleService.instance.reconcilePomodoroFromNative(),
          isFalse,
        );

        // Reconciling a paused snapshot stops ticking and updates paused state.
        pendingSnapshot = <String, Object?>{
          'isActive': true,
          'isRunning': false,
          'isBreak': false,
          'remainingSeconds': 845,
          'totalSeconds': 1500,
          'endTimeMs': null,
        };
        final bool appliedPaused = await StudyBubbleService.instance
            .reconcilePomodoroFromNative();
        expect(appliedPaused, isTrue);
        expect(timer.isActive, isTrue);
        expect(timer.isRunning, isFalse);
        expect(timer.isPaused, isTrue);
        expect(timer.remainingSeconds, 845);
        expect(echoSyncCalls, 0);

        // Reconciling a reset/idle snapshot returns controller to idle.
        pendingSnapshot = <String, Object?>{
          'isActive': false,
          'isRunning': false,
          'isBreak': false,
          'remainingSeconds': 1500,
          'totalSeconds': 1500,
          'endTimeMs': null,
        };
        final bool appliedReset = await StudyBubbleService.instance
            .reconcilePomodoroFromNative();
        expect(appliedReset, isTrue);
        expect(timer.isActive, isFalse);
        expect(timer.isRunning, isFalse);
        expect(timer.isPaused, isFalse);
        expect(echoSyncCalls, 0);

        PomodoroTimerController.instance.resetForTest();
      },
    );

    testWidgets(
      'syncHomeWidget sends due cardsJson and streakDays over study_bubble channel',
      (WidgetTester tester) async {
        final MockStudyRepository repository = createTestStudyRepository();
        const MethodChannel channel = MethodChannel(
          StudyBubbleService.channelName,
        );
        final List<Map<Object?, Object?>> recordedPayloads =
            <Map<Object?, Object?>>[];

        StudyBubbleService.instance.allowChannelInTests = true;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (MethodCall call) async {
              if (call.method == 'syncWidgetData') {
                recordedPayloads.add(
                  Map<Object?, Object?>.from(
                    call.arguments as Map<Object?, Object?>,
                  ),
                );
                return true;
              }
              return null;
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(channel, null);
        });

        await StudyBubbleService.instance.syncHomeWidget(
          repository: repository,
        );

        expect(recordedPayloads, hasLength(1));
        final Map<Object?, Object?> payload = recordedPayloads.first;
        expect(payload['streakDays'], isA<int>());
        expect(payload['cardsJson'], isA<String>());

        final List<dynamic> decodedCards =
            jsonDecode(payload['cardsJson']! as String) as List<dynamic>;
        expect(decodedCards, isNotEmpty);
        final Map<String, dynamic> firstCard =
            decodedCards.first as Map<String, dynamic>;
        expect(firstCard['deckTitle'], isA<String>());
        expect(firstCard['front'], isA<String>());
        expect(firstCard['back'], isA<String>());

        final int expectedStreak =
            (await repository.fetchStudyStreak()).currentDays;
        expect(payload['streakDays'], expectedStreak);
      },
    );

    testWidgets(
      'checkPermissions reads notificationsGranted and requestNotificationPermission invokes study_bubble channel',
      (WidgetTester tester) async {
        const MethodChannel channel = MethodChannel(
          StudyBubbleService.channelName,
        );
        bool notificationsGranted = false;
        int requestCalls = 0;

        StudyBubbleService.instance.allowChannelInTests = true;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (MethodCall call) async {
              if (call.method == 'checkPermissions') {
                return <String, Object>{
                  'overlayGranted': true,
                  'usageAccessGranted': false,
                  'notificationsGranted': notificationsGranted,
                };
              }
              if (call.method == 'requestNotificationPermission') {
                requestCalls++;
                notificationsGranted = true;
                return true;
              }
              return null;
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(channel, null);
        });

        final StudyBubblePermissions before = await StudyBubbleService.instance
            .checkPermissions();
        expect(before.overlayGranted, isTrue);
        expect(before.usageAccessGranted, isFalse);
        expect(before.notificationsGranted, isFalse);

        final bool granted = await StudyBubbleService.instance
            .requestNotificationPermission();
        expect(granted, isTrue);
        expect(requestCalls, 1);

        final StudyBubblePermissions after = await StudyBubbleService.instance
            .checkPermissions();
        expect(after.notificationsGranted, isTrue);
      },
    );

    testWidgets(
      'syncDueCards, syncHomeWidget, and StudyBubbleScreen handle empty repositories cleanly',
      (WidgetTester tester) async {
        final MockStudyRepository emptyRepository = MockStudyRepository();
        const MethodChannel channel = MethodChannel(
          StudyBubbleService.channelName,
        );
        final List<Map<Object?, Object?>> widgetPayloads =
            <Map<Object?, Object?>>[];

        StudyBubbleService.instance.allowChannelInTests = true;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (MethodCall call) async {
              if (call.method == 'syncWidgetData') {
                widgetPayloads.add(
                  Map<Object?, Object?>.from(
                    call.arguments as Map<Object?, Object?>,
                  ),
                );
                return true;
              }
              if (call.method == 'syncDueCards') {
                return true;
              }
              return null;
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(channel, null);
        });

        final BubbleSyncSummary summary = await StudyBubbleService.instance
            .syncDueCards(emptyRepository);
        expect(summary.cardCount, 0);
        expect(summary.deckCount, 0);

        await StudyBubbleService.instance.syncHomeWidget(
          repository: emptyRepository,
        );
        expect(widgetPayloads, isNotEmpty);
        expect(
          jsonDecode(widgetPayloads.last['cardsJson']! as String),
          isEmpty,
        );

        await tester.binding.setSurfaceSize(const Size(430, 960));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: StudyBubbleScreen(repository: emptyRepository),
          ),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('bubble_synced_cards_count')),
          findsOneWidget,
        );
        final Finder syncButton = find.byKey(
          const ValueKey('bubble_sync_cards_button'),
        );
        await tester.scrollUntilVisible(
          syncButton,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(syncButton);
        await tester.pumpAndSettle();
        expect(
          find.text('No flashcards found yet. Create a deck to sync!'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'restoreShieldIfEnabled forwards updateShieldConfig only when shield is enabled and overlay is granted',
      (WidgetTester tester) async {
        final MockStudyRepository repository = createTestStudyRepository();
        const MethodChannel channel = MethodChannel(
          StudyBubbleService.channelName,
        );
        bool overlayGranted = false;
        final List<Map<Object?, Object?>> shieldUpdates =
            <Map<Object?, Object?>>[];

        StudyBubbleService.instance.allowChannelInTests = true;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (MethodCall call) async {
              if (call.method == 'checkPermissions') {
                return <String, Object>{
                  'overlayGranted': overlayGranted,
                  'usageAccessGranted': true,
                  'notificationsGranted': true,
                };
              }
              if (call.method == 'syncDueCards' ||
                  call.method == 'syncWidgetData') {
                return true;
              }
              if (call.method == 'updateShieldConfig') {
                shieldUpdates.add(
                  Map<Object?, Object?>.from(
                    call.arguments as Map<Object?, Object?>,
                  ),
                );
                return overlayGranted;
              }
              return null;
            });
        addTearDown(() {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(channel, null);
        });

        await StudyBubbleService.instance.saveShieldConfig(
          DoomscrollShieldConfig.defaults.copyWith(
            enabled: true,
            thresholdMinutes: 1,
          ),
        );
        shieldUpdates.clear();

        // Missing overlay permission: should not restore/start yet.
        expect(
          await StudyBubbleService.instance.restoreShieldIfEnabled(
            repository: repository,
          ),
          isFalse,
        );
        expect(shieldUpdates, isEmpty);

        // Once overlay permission is granted: syncs and forwards shield config.
        overlayGranted = true;
        expect(
          await StudyBubbleService.instance.restoreShieldIfEnabled(
            repository: repository,
          ),
          isTrue,
        );
        expect(shieldUpdates, hasLength(1));
        expect(shieldUpdates.first['enabled'], isTrue);
        expect(shieldUpdates.first['thresholdMinutes'], 1);
      },
    );
  });
}
