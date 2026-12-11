import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../features/account/presentation/screens/account_screen.dart';
import '../../features/auth/data/auth_repository.dart';
import '../../features/decks/data/deck_repository.dart';
import '../../features/flashcards/data/repositories/mock_study_repository.dart';
import '../../features/flashcards/data/services/local_ai_study_service.dart';
import '../../features/flashcards/data/services/process_text_capture_service.dart';
import '../../features/flashcards/data/services/study_bubble_service.dart';
import '../../features/flashcards/domain/models/deck.dart';
import '../../features/flashcards/domain/models/flashcard.dart';
import '../../features/flashcards/domain/models/study_goal.dart';
import '../../features/flashcards/domain/models/study_progress.dart';
import '../../features/flashcards/domain/models/study_streak.dart';
import '../../features/flashcards/domain/repositories/study_repository.dart';
import '../../features/flashcards/domain/services/ai_study_service.dart';
import '../../features/flashcards/domain/services/flashcard_generator_service.dart';
import '../../features/flashcards/domain/services/pomodoro_timer_controller.dart';
import '../../features/flashcards/presentation/screens/ai_study_screen.dart';
import '../../features/flashcards/presentation/screens/create_deck_screen.dart';
import '../../features/flashcards/presentation/screens/deck_library_screen.dart';
import '../../features/flashcards/presentation/screens/review_generated_cards_screen.dart';
import '../../features/flashcards/presentation/screens/study_tools_screen.dart';
import '../../features/flashcards/presentation/widgets/process_text_flashcard_sheet.dart';
import '../../features/home/presentation/screens/home_screen.dart';
import '../../features/home/presentation/screens/global_search_screen.dart';
import '../../features/notes/data/notes_repository.dart';
import '../../features/notes/domain/models/note_item.dart';
import '../../features/notes/presentation/screens/notes_screen.dart';
import '../services/owli_sound_service.dart';
import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import '../widgets/cosmic_background.dart';
import '../widgets/cosmic_motion.dart';
import '../widgets/cosmic_snackbar.dart';
import 'quick_actions_sheet.dart';

/// Root 4-tab Cosmic Purple navigation shell (`Home`, `Notes`, `Study`,
/// `Account`) shared by the authenticated release router and [ShellPreviewApp].
///
/// Wires lifecycle reconciliation for the persistent [PomodoroTimerController]
/// mini-timer bar, [StudyBubbleService] overlay card ratings & Pomodoro quick
/// actions, [ProcessTextCaptureService] highlight imports, and
/// [OwliSoundService] audio preferences.
class AppShell extends StatefulWidget {
  const AppShell({
    super.key,
    this.initialIndex = 0,
    this.studyRepository,
    this.studySubjectId,
    this.flashcardGeneratorService,
    this.aiStudyService,
    this.notesRepository,
    this.profileName,
    this.onSignOut,
  }) : assert(studyRepository == null || studySubjectId != null);

  final int initialIndex;
  final StudyRepository? studyRepository;
  final String? studySubjectId;
  final FlashcardGeneratorService? flashcardGeneratorService;
  final AiStudyService? aiStudyService;
  final NotesRepository? notesRepository;
  final String? profileName;
  final Future<void> Function()? onSignOut;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late int _index = widget.initialIndex;
  late int _previousIndex = widget.initialIndex;
  int _slideDirection = 1;
  bool _isQuickActionsOpen = false;
  bool _isProcessTextSheetOpen = false;
  StreamSubscription<String>? _processTextSubscription;
  StreamSubscription<Object?>? _decksSubscription;
  StreamSubscription<Object?>? _progressSubscription;
  StreamSubscription<Object?>? _studyDaysSubscription;
  Timer? _dashboardSyncDebounce;
  int _dashboardLoadGeneration = 0;
  int _notesCount = 0;
  int _decksCount = 0;
  int _learnedCount = 0;
  int _totalCardsCount = 0;
  int _streakDays = 0;
  int _todayFocusMinutes = 0;
  int _weeklyFocusMinutes = 0;
  int _weeklyFocusGoalMinutes = StudyGoal.defaults.weeklyFocusMinuteTarget;
  String? _activeDeckTitle;
  int _activeDeckCardCount = 0;
  List<HomeRecentNote> _recentNotes = const <HomeRecentNote>[];
  late int _lastTimerCompletionVersion;

  final PageStorageBucket _pageStorageBucket = PageStorageBucket();
  final GlobalKey<NotesScreenState> _notesKey = GlobalKey<NotesScreenState>();
  GlobalKey<DeckLibraryScreenState> _deckLibraryKey =
      GlobalKey<DeckLibraryScreenState>();

  final List<double> _tabScrollOffsets = <double>[0.0, 0.0, 0.0, 0.0];
  final ValueNotifier<double> _activeScrollOffsetNotifier =
      ValueNotifier<double>(0.0);

  late final AnimationController _tabController;
  late final CurvedAnimation _tabAnimation;

  @override
  void initState() {
    super.initState();
    final PomodoroTimerController timer = PomodoroTimerController.instance;
    if (widget.studyRepository != null) {
      timer.attachRepository(widget.studyRepository);
    }
    _lastTimerCompletionVersion = timer.completionVersion;
    timer.addListener(_handleTimerControllerChanged);
    _subscribeDashboardStreams();
    _loadDashboardData();
    _tabController =
        AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 320),
          value: 1.0,
        )..addStatusListener((AnimationStatus status) {
          if (status == AnimationStatus.completed && mounted) {
            setState(() {
              _previousIndex = _index;
            });
          }
        });
    _tabAnimation = CurvedAnimation(
      parent: _tabController,
      curve: Curves.easeOutCubic,
    );
    _processTextSubscription = ProcessTextCaptureService.instance.onTextReceived
        .listen(_handleIncomingProcessText);
    ProcessTextCaptureService.instance.initialize();
    WidgetsBinding.instance.addObserver(this);
    StudyBubbleService.instance.initialize(
      onRatingsUpdated: _flushOverlayRatings,
    );
    unawaited(OwliSoundService.instance.loadPreference());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (widget.studyRepository == null) {
        _loadDashboardData();
      }
      _checkInitialProcessText();
      _flushOverlayRatings();
      _reconcileOverlayPomodoro();
      _restoreDoomscrollShield();
    });
  }

  @override
  void didUpdateWidget(covariant AppShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.studyRepository != widget.studyRepository ||
        oldWidget.studyRepository?.userId != widget.studyRepository?.userId ||
        oldWidget.studySubjectId != widget.studySubjectId) {
      _deckLibraryKey = GlobalKey<DeckLibraryScreenState>();
      if (widget.studyRepository != null) {
        PomodoroTimerController.instance.attachRepository(
          widget.studyRepository,
        );
      }
      unawaited(_stopDashboardSyncing());
      _subscribeDashboardStreams();
      _loadDashboardData();
    }
  }

  void _subscribeDashboardStreams() {
    final StudyRepository? repository = widget.studyRepository;
    final DeckRepository? deckRepository = repository is DeckRepository
        ? repository as DeckRepository
        : null;
    if (deckRepository == null) return;

    void onRemoteUpdate(Object? _) {
      if (!mounted) return;
      _scheduleDashboardRefresh();
    }

    try {
      _decksSubscription = deckRepository.watchMyDecks().listen(
        onRemoteUpdate,
        onError: (_) {},
      );
      _progressSubscription = deckRepository.watchMyProgress().listen(
        onRemoteUpdate,
        onError: (_) {},
      );
      _studyDaysSubscription = deckRepository.watchMyStudyDays().listen(
        onRemoteUpdate,
        onError: (_) {},
      );
    } catch (_) {
      // Non-fatal; explicit lifecycle and navigation refreshes remain active.
    }
  }

  void _scheduleDashboardRefresh() {
    _dashboardSyncDebounce?.cancel();
    _dashboardSyncDebounce = Timer(const Duration(milliseconds: 150), () {
      if (mounted) {
        unawaited(_loadDashboardData());
      }
    });
  }

  Future<void> _stopDashboardSyncing() async {
    _dashboardSyncDebounce?.cancel();
    _dashboardSyncDebounce = null;
    await _decksSubscription?.cancel();
    _decksSubscription = null;
    await _progressSubscription?.cancel();
    _progressSubscription = null;
    await _studyDaysSubscription?.cancel();
    _studyDaysSubscription = null;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _dashboardSyncDebounce?.cancel();
    _decksSubscription?.cancel();
    _progressSubscription?.cancel();
    _studyDaysSubscription?.cancel();
    _processTextSubscription?.cancel();
    PomodoroTimerController.instance.removeListener(
      _handleTimerControllerChanged,
    );
    _activeScrollOffsetNotifier.dispose();
    _tabAnimation.dispose();
    _tabController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    PomodoroTimerController.instance.handleAppLifecycleState(state);
    if (state == AppLifecycleState.resumed) {
      _flushOverlayRatings();
      _reconcileOverlayPomodoro();
      _loadDashboardData();
    }
  }

  Future<void> _reconcileOverlayPomodoro() async {
    try {
      await StudyBubbleService.instance.reconcilePomodoroFromNative();
    } catch (_) {
      // Non-fatal; timer keeps its local state if native sync is unavailable.
    }
  }

  Future<void> _restoreDoomscrollShield() async {
    try {
      await StudyBubbleService.instance.restoreShieldIfEnabled(
        repository: _resolveStudyRepository(),
      );
    } catch (_) {
      // Non-fatal; shield stays configurable from StudyBubbleScreen.
    }
  }

  Future<void> _flushOverlayRatings() async {
    try {
      final int flushed = await StudyBubbleService.instance.flushPendingRatings(
        _resolveStudyRepository(),
      );
      if (flushed > 0 && mounted) {
        await _deckLibraryKey.currentState?.reloadDecks();
        await _loadDashboardData();
      }
    } catch (_) {
      // Non-fatal; ratings remain flushed best-effort.
    }
  }

  void _handleTimerControllerChanged() {
    final PomodoroTimerController timer = PomodoroTimerController.instance;
    if (timer.completionVersion != _lastTimerCompletionVersion) {
      _lastTimerCompletionVersion = timer.completionVersion;
      _loadDashboardData();
    }
  }

  Future<void> _signOut() async {
    await _stopDashboardSyncing();
    await _notesKey.currentState?.stopSyncing();
    PomodoroTimerController.instance.reset();
    if (widget.onSignOut != null) {
      await widget.onSignOut!();
    } else if (Firebase.apps.isNotEmpty) {
      await AuthRepository().signOut();
    }
    if (!mounted) return;
    Navigator.of(
      context,
      rootNavigator: true,
    ).popUntil((Route<dynamic> route) => route.isFirst);
    GoRouter.maybeOf(context)?.go('/login');
  }

  void _selectTab(int index) {
    if (index == 0 || index == 3) _loadDashboardData();
    if (index == _index) return;
    setState(() {
      _previousIndex = _index;
      _slideDirection = index > _index ? 1 : -1;
      _index = index;
    });
    _activeScrollOffsetNotifier.value = _tabScrollOffsets[index];
    _tabController.forward(from: 0.0);
  }

  StudyRepository _resolveStudyRepository() {
    return widget.studyRepository ??
        _deckLibraryKey.currentState?.repository ??
        MockStudyRepository();
  }

  Future<void> _openStudyTools() async {
    final StudyRepository repository = _resolveStudyRepository();
    PomodoroTimerController.instance.attachRepository(repository);
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => StudyToolsScreen(repository: repository),
      ),
    );
    if (mounted) {
      _loadDashboardData();
    }
  }

  Future<void> _checkInitialProcessText() async {
    final String? initialText = await ProcessTextCaptureService.instance
        .consumeInitialText();
    if (!mounted || initialText == null) return;
    await _handleIncomingProcessText(initialText);
  }

  Future<void> _handleIncomingProcessText(String capturedText) async {
    if (!mounted || _isProcessTextSheetOpen) return;
    final String trimmed = capturedText.trim();
    if (trimmed.isEmpty) return;

    final DeckLibraryScreenState? deckState = _deckLibraryKey.currentState;
    final StudyRepository repository = _resolveStudyRepository();
    final String subjectId =
        widget.studySubjectId ?? deckState?.subjectId ?? 'mock-subject';

    _isProcessTextSheetOpen = true;
    ProcessTextCaptureResult? result;
    try {
      result = await showProcessTextFlashcardSheet(
        context,
        capturedText: trimmed,
        repository: repository,
        subjectId: subjectId,
        generatorService: widget.flashcardGeneratorService,
      );
    } finally {
      _isProcessTextSheetOpen = false;
    }

    if (!mounted || result == null) return;

    switch (result) {
      case ProcessTextSavedSingleCardResult(
        :final String deckTitle,
        :final bool createdNewDeck,
      ):
        showCosmicSnackBar(
          context,
          createdNewDeck
              ? 'Created "$deckTitle" and saved flashcard!'
              : 'Saved flashcard to "$deckTitle"!',
        );
        await _deckLibraryKey.currentState?.reloadDecks();
        await _loadDashboardData();
      case ProcessTextGenerateAiCardsResult(
        :final NoteItem sourceNote,
        :final List<GeneratedFlashcardDraft> drafts,
      ):
        final int? savedCount = await Navigator.of(context).push<int>(
          MaterialPageRoute<int>(
            builder: (_) => ReviewGeneratedCardsScreen(
              sourceNoteTitle: sourceNote.title,
              initialDrafts: drafts,
              repository: repository,
              subjectId: subjectId,
            ),
          ),
        );
        if (!mounted || savedCount == null) return;
        _selectTab(2);
        await _deckLibraryKey.currentState?.reloadDecks();
        await _loadDashboardData();
      case ProcessTextStudyWithAiResult(:final NoteItem sourceNote):
        await Navigator.of(context).push<void>(
          MaterialPageRoute<void>(
            builder: (_) => AiStudyScreen(
              note: sourceNote,
              service: widget.aiStudyService ?? const LocalAiStudyService(),
            ),
          ),
        );
    }
  }

  String _localDayKey(DateTime date) {
    final DateTime local = date.toLocal();
    return '${local.year.toString().padLeft(4, '0')}'
        '${local.month.toString().padLeft(2, '0')}'
        '${local.day.toString().padLeft(2, '0')}';
  }

  Future<void> _loadDashboardData() async {
    final StudyRepository? repository =
        widget.studyRepository ?? _deckLibraryKey.currentState?.repository;
    final NotesRepository? notesRepository = widget.notesRepository;
    if (repository == null && notesRepository == null) return;

    final int loadId = ++_dashboardLoadGeneration;

    // 1. Notes & subjects (isolated so a notes read error never blocks study
    // progress on the Home Dashboard).
    if (notesRepository != null) {
      try {
        final List<NoteItem> notes = await notesRepository.fetchNotes();
        final List<SubjectItem> subjects = await notesRepository
            .fetchSubjects();
        if (!mounted || loadId != _dashboardLoadGeneration) return;

        final Map<String, String> subjectNames = <String, String>{
          for (final SubjectItem subject in subjects) subject.id: subject.name,
        };
        final List<HomeRecentNote> recentNotes = notes
            .take(2)
            .map(
              (NoteItem note) => HomeRecentNote(
                title: note.title,
                subject: subjectNames[note.subjectId] ?? 'Subject',
                editedLabel: 'Edited ${note.formattedLastEdited()}',
              ),
            )
            .toList(growable: false);

        setState(() {
          _notesCount = notes.length;
          _recentNotes = recentNotes;
        });
      } catch (_) {
        // Keep previously loaded notes stats if a notes read fails.
      }
    }

    if (repository == null) return;

    // 2. Primary flashcard study metrics: decks, total cards, mastered count,
    // and active deck. Always committed independently of streak/goal queries.
    List<StudyProgress> allValidProgress = const <StudyProgress>[];
    try {
      final List<Deck> decks = await repository.fetchDecks();
      final List<Deck> visibleDecks = decks
          .where((Deck deck) => !deck.isInTrash)
          .toList(growable: false);
      final List<Deck> activeDecks = visibleDecks
          .where((Deck deck) => !deck.isArchived)
          .toList(growable: false);
      final List<List<Flashcard>> cardGroups = await Future.wait(
        visibleDecks.map(
          (Deck deck) => repository.fetchFlashcards(deckId: deck.id),
        ),
      );
      final List<List<StudyProgress>> progressGroups = await Future.wait(
        visibleDecks.map(
          (Deck deck) => repository.fetchProgress(deckId: deck.id),
        ),
      );
      if (!mounted || loadId != _dashboardLoadGeneration) return;

      final Map<String, int> cardCountByDeckId = <String, int>{};
      final Map<String, DateTime> lastStudiedByDeckId = <String, DateTime>{};
      final List<StudyProgress> validProgress = <StudyProgress>[];
      int totalCards = 0;
      int learned = 0;

      for (int i = 0; i < visibleDecks.length; i++) {
        final Deck deck = visibleDecks[i];
        final List<Flashcard> cards = cardGroups[i];
        cardCountByDeckId[deck.id] = cards.length;
        totalCards += cards.length;

        final Set<String> cardIds = cards
            .map((Flashcard card) => card.id)
            .toSet();
        for (final StudyProgress record in progressGroups[i]) {
          if (!cardIds.contains(record.cardId)) continue;
          validProgress.add(record);
          if (record.lastResult == StudyResult.gotIt) {
            learned++;
          }
          final DateTime? previous = lastStudiedByDeckId[deck.id];
          if (previous == null || record.lastReviewedAt.isAfter(previous)) {
            lastStudiedByDeckId[deck.id] = record.lastReviewedAt;
          }
        }
      }

      allValidProgress = validProgress;

      Deck? featuredDeck = activeDecks.isEmpty ? null : activeDecks.first;
      DateTime? latestReviewedAt;
      for (final Deck deck in activeDecks) {
        final DateTime? reviewedAt = lastStudiedByDeckId[deck.id];
        if (reviewedAt != null &&
            (latestReviewedAt == null ||
                reviewedAt.isAfter(latestReviewedAt))) {
          latestReviewedAt = reviewedAt;
          featuredDeck = deck;
        }
      }

      setState(() {
        _decksCount = visibleDecks.length;
        _learnedCount = learned;
        _totalCardsCount = totalCards;
        _activeDeckTitle = featuredDeck?.title ?? 'No decks yet';
        _activeDeckCardCount = featuredDeck == null
            ? 0
            : (cardCountByDeckId[featuredDeck.id] ?? 0);
      });
    } catch (_) {
      // Keep the dashboard usable if a deck/progress read fails; feature
      // screens show their own actionable errors when users open them.
    }

    // 3. Streak & focus activity (isolated, with fallback streak derived from
    // card progress timestamps if studyDays rules are not yet deployed).
    StudyStreak? serverStreak;
    try {
      serverStreak = await repository.fetchStudyStreak();
    } catch (_) {
      // Fall back to progress-derived streak below.
    }

    final StudyStreak fallbackStreak = StudyStreak.fromDayKeys(
      allValidProgress.map(
        (StudyProgress record) => _localDayKey(record.lastReviewedAt),
      ),
    );
    final int resolvedStreakDays =
        (serverStreak != null && serverStreak.currentDays > 0)
        ? serverStreak.currentDays
        : fallbackStreak.currentDays;

    if (mounted && loadId == _dashboardLoadGeneration) {
      setState(() {
        _streakDays = resolvedStreakDays;
        if (serverStreak != null) {
          _todayFocusMinutes = serverStreak.todayFocusMinutes;
          _weeklyFocusMinutes = serverStreak.weeklyFocusMinutes;
        }
      });
    }

    // 4. Weekly study goal (isolated so a missing rule/doc never blocks
    // progress or streak rendering).
    try {
      final StudyGoal goal = await repository.fetchStudyGoal();
      if (mounted && loadId == _dashboardLoadGeneration) {
        setState(() {
          _weeklyFocusGoalMinutes = goal.weeklyFocusMinuteTarget;
        });
      }
    } catch (_) {
      // Keep default/current weekly focus goal.
    }

    if (mounted && loadId == _dashboardLoadGeneration) {
      unawaited(
        StudyBubbleService.instance.syncHomeWidget(repository: repository),
      );
    }
  }

  Future<void> _openGlobalSearch() async {
    final NotesRepository? notesRepository = widget.notesRepository;
    final StudyRepository? studyRepository = widget.studyRepository;
    if (notesRepository == null || studyRepository == null) return;

    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => GlobalSearchScreen(
          notesRepository: notesRepository,
          studyRepository: studyRepository,
          onOpenNotes: () => _selectTab(1),
          onOpenDecks: () => _selectTab(2),
        ),
      ),
    );
    if (mounted) {
      unawaited(_loadDashboardData());
    }
  }

  Future<void> _openQuickActions() async {
    if (_isQuickActionsOpen) return;

    final List<NoteItem> savedNotes =
        _notesKey.currentState?.currentNotes ?? const <NoteItem>[];

    setState(() => _isQuickActionsOpen = true);
    QuickActionsSheetResult? result;
    try {
      result = await showQuickActionsSheet(
        context,
        availableNotes: savedNotes,
        generatorService: widget.flashcardGeneratorService,
      );
    } finally {
      if (mounted) {
        setState(() => _isQuickActionsOpen = false);
      }
    }

    if (!mounted || result == null) return;

    switch (result) {
      case QuickActionShortcutResult(:final QuickActionType action):
        switch (action) {
          case QuickActionType.newNote:
            _selectTab(1);
            await _notesKey.currentState?.openNewNote();
            if (mounted) unawaited(_loadDashboardData());
          case QuickActionType.newDeck:
            _selectTab(2);
            final DeckLibraryScreenState? deckState =
                _deckLibraryKey.currentState;
            if (deckState != null) {
              await deckState.openCreateDeck();
            } else {
              await Navigator.of(context).push<DeckDraft>(
                MaterialPageRoute<DeckDraft>(
                  builder: (_) => const CreateDeckScreen(),
                ),
              );
            }
            if (mounted) unawaited(_loadDashboardData());
          case QuickActionType.newSubject:
            _selectTab(1);
            await _notesKey.currentState?.openNewSubjectDialog();
            if (mounted) unawaited(_loadDashboardData());
          case QuickActionType.focusTimer:
            await _openStudyTools();
        }
      case GeneratedFlashcardsResult(
        :final NoteItem sourceNote,
        :final List<GeneratedFlashcardDraft> drafts,
      ):
        final DeckLibraryScreenState? deckState = _deckLibraryKey.currentState;
        final StudyRepository repository =
            widget.studyRepository ??
            deckState?.repository ??
            MockStudyRepository();
        final String subjectId =
            widget.studySubjectId ?? deckState?.subjectId ?? 'mock-subject';

        final int? savedCount = await Navigator.of(context).push<int>(
          MaterialPageRoute<int>(
            builder: (_) => ReviewGeneratedCardsScreen(
              sourceNoteTitle: sourceNote.title,
              initialDrafts: drafts,
              repository: repository,
              subjectId: subjectId,
            ),
          ),
        );

        if (!mounted || savedCount == null) return;
        _selectTab(2);
        await _deckLibraryKey.currentState?.reloadDecks();
        await _loadDashboardData();
      case AiStudyRequestedResult(:final NoteItem sourceNote):
        await Navigator.of(context).push<void>(
          MaterialPageRoute<void>(
            builder: (_) => AiStudyScreen(
              note: sourceNote,
              service: widget.aiStudyService ?? const LocalAiStudyService(),
            ),
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final StudyRepository? repository = widget.studyRepository;

    final List<Widget> tabs = <Widget>[
      HomeScreen(
        key: const PageStorageKey<String>('tab_home'),
        showBackground: false,
        displayName: widget.profileName,
        onViewAllNotes: () => _selectTab(1),
        onSearch: widget.notesRepository == null || repository == null
            ? null
            : _openGlobalSearch,
        onResumeStudy: () => _selectTab(2),
        onOpenStudyTools: _openStudyTools,
        activeDeckTitle: _activeDeckTitle,
        activeDeckCardCount: _activeDeckCardCount,
        recentNotes: _recentNotes,
        notesCount: _notesCount,
        decksCount: _decksCount,
        learnedCount: _learnedCount,
        totalCardsCount: _totalCardsCount,
        streakDays: _streakDays,
        todayFocusMinutes: _todayFocusMinutes,
        weeklyFocusMinutes: _weeklyFocusMinutes,
        weeklyFocusGoalMinutes: _weeklyFocusGoalMinutes,
      ),
      NotesScreen(
        key: _notesKey,
        repository: widget.notesRepository,
        showBackground: false,
      ),
      if (repository == null)
        DeckLibraryScreen(
          key: _deckLibraryKey,
          onOpenStudyTools: _openStudyTools,
          onDataChanged: _loadDashboardData,
          showBackground: false,
        )
      else
        DeckLibraryScreen.withRepository(
          key: _deckLibraryKey,
          repository: repository,
          subjectId: widget.studySubjectId!,
          onOpenStudyTools: _openStudyTools,
          onDataChanged: _loadDashboardData,
          showBackground: false,
        ),
      AccountScreen(
        key: const PageStorageKey<String>('tab_account'),
        displayName: widget.profileName,
        onSignOutAsync: _signOut,
        showBackground: false,
        notesCount: _notesCount,
        decksCount: _decksCount,
        learnedCount: _learnedCount,
      ),
    ];

    final Listenable skyRepaint = Listenable.merge(<Listenable>[
      _tabAnimation,
      _activeScrollOffsetNotifier,
    ]);

    return Scaffold(
      backgroundColor: AppColors.cosmicGradientBottom,
      extendBody: true,
      body: PageStorage(
        bucket: _pageStorageBucket,
        child: AnimatedBuilder(
          animation: skyRepaint,
          builder: (BuildContext context, Widget? _) {
            final double t = _tabAnimation.value;
            final bool isTransitioning =
                _tabController.isAnimating && _previousIndex != _index;

            final double startSkyX = -_previousIndex * 18.0;
            final double targetSkyX = -_index * 18.0;
            final double skyParallaxX = isTransitioning
                ? startSkyX + ((targetSkyX - startSkyX) * t)
                : targetSkyX;

            final double startScrollY = _tabScrollOffsets[_previousIndex];
            final double targetScrollY = _tabScrollOffsets[_index];
            final double skyScrollY = isTransitioning
                ? startScrollY + ((targetScrollY - startScrollY) * t)
                : targetScrollY;

            // Keep the active (incoming) tab last so it glides over the
            // receding outgoing tab while sharing the persistent cosmic sky.
            // Each child carries a stable ValueKey<int>(i) so Flutter moves
            // elements in place without unmounting or resetting tab state.
            final List<int> paintOrder = <int>[
              for (int i = 0; i < tabs.length; i++)
                if (i != _index) i,
              _index,
            ];

            return CosmicBackground(
              key: const ValueKey<String>('app_shell_shared_sky'),
              scrollOffset: skyScrollY,
              horizontalParallax: skyParallaxX,
              child: Stack(
                fit: StackFit.expand,
                children: paintOrder
                    .map((int i) {
                      final bool isCurrent = i == _index;
                      final bool isOutgoing =
                          isTransitioning && i == _previousIndex;
                      final bool isVisible = isCurrent || isOutgoing;

                      double dxFraction = 0.0;
                      double scale = 1.0;
                      double opacity = 1.0;

                      if (isTransitioning) {
                        if (isCurrent) {
                          // Incoming tab glides across the shared sky at 1.0
                          // opacity while settling from 0.96 -> 1.0 scale.
                          dxFraction = _slideDirection * (1.0 - t);
                          scale = 0.96 + (0.04 * t);
                          opacity = 1.0;
                        } else if (isOutgoing) {
                          // Outgoing foreground drifts back, scales to 0.93, and
                          // dissolves cleanly so cards never ghost behind the
                          // incoming tab over the transparent shared sky.
                          dxFraction = -_slideDirection * 0.28 * t;
                          scale = 1.0 - (0.07 * t);
                          opacity = (1.0 - (t * 1.25)).clamp(0.0, 1.0);
                        }
                      }

                      return Offstage(
                        key: ValueKey<int>(i),
                        offstage: !isVisible,
                        child: TickerMode(
                          enabled: isVisible,
                          child: IgnorePointer(
                            ignoring: !isCurrent,
                            child: NotificationListener<ScrollNotification>(
                              onNotification:
                                  (ScrollNotification notification) {
                                    if (notification.metrics.axis ==
                                        Axis.vertical) {
                                      final double pixels =
                                          notification.metrics.pixels;
                                      if (_tabScrollOffsets[i] != pixels) {
                                        _tabScrollOffsets[i] = pixels;
                                        if (i == _index) {
                                          _activeScrollOffsetNotifier.value =
                                              pixels;
                                        }
                                      }
                                    }
                                    return false;
                                  },
                              child: CosmicTabTransitionScope(
                                progress: isTransitioning && isCurrent
                                    ? t
                                    : 1.0,
                                slideDirection: _slideDirection,
                                isIncoming: isTransitioning && isCurrent,
                                child: FractionalTranslation(
                                  key: ValueKey<String>('tab_slide_$i'),
                                  translation: Offset(dxFraction, 0.0),
                                  child: Transform.scale(
                                    key: ValueKey<String>('tab_scale_$i'),
                                    scale: scale,
                                    child: Opacity(
                                      key: ValueKey<String>('tab_opacity_$i'),
                                      opacity: opacity.clamp(0.0, 1.0),
                                      child: tabs[i],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    })
                    .toList(growable: false),
              ),
            );
          },
        ),
      ),
      bottomNavigationBar: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          AnimatedBuilder(
            animation: PomodoroTimerController.instance,
            builder: (BuildContext context, Widget? _) {
              final PomodoroTimerController controller =
                  PomodoroTimerController.instance;
              if (!controller.isActive) {
                return const SizedBox.shrink();
              }
              return Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: _CosmicMiniTimerBar(
                  controller: controller,
                  onOpenTimer: _openStudyTools,
                ),
              );
            },
          ),
          _CosmicFloatingNavBar(
            selectedIndex: _index,
            isQuickActionsOpen: _isQuickActionsOpen,
            onTabSelected: _selectTab,
            onQuickActionsPressed: _openQuickActions,
          ),
        ],
      ),
    );
  }
}

class _CosmicMiniTimerBar extends StatelessWidget {
  const _CosmicMiniTimerBar({
    required this.controller,
    required this.onOpenTimer,
  });

  final PomodoroTimerController controller;
  final VoidCallback onOpenTimer;

  @override
  Widget build(BuildContext context) {
    final bool isRunning = controller.isRunning;
    final bool isBreak = controller.isBreak;
    final String phaseLabel = isBreak ? 'Break' : 'Focus';
    final Color accentColor = isBreak
        ? AppColors.brightAqua
        : AppColors.goldAccent;

    return Container(
      key: const ValueKey('pomodoro_mini_timer_bar'),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: <Color>[Color(0xFF3B1A7A), Color(0xFF261058)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(AppSpacing.radiusPill),
        border: Border.all(
          color: AppColors.primaryPurpleLight.withValues(alpha: 0.55),
          width: 1.2,
        ),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: AppColors.cosmicGradientBottom.withValues(alpha: 0.36),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Row(
        children: <Widget>[
          Icon(
            isBreak ? Icons.coffee_rounded : Icons.timer_rounded,
            color: accentColor,
            size: 18,
          ),
          const SizedBox(width: 8),
          Text(
            controller.formattedTime,
            key: const ValueKey('mini_timer_clock'),
            style: const TextStyle(
              color: Colors.white,
              fontSize: 14.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.3,
            ),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              isRunning ? '• $phaseLabel' : '• $phaseLabel paused',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.86),
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 6),
          Material(
            color: Colors.white.withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(AppSpacing.radiusPill),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: const ValueKey('mini_timer_toggle_button'),
              onTap: controller.togglePauseResume,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(
                      isRunning
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                      color: Colors.white,
                      size: 16,
                    ),
                    const SizedBox(width: 3),
                    Text(
                      isRunning ? 'Pause' : 'Resume',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),
          Material(
            color: AppColors.cardSurface,
            borderRadius: BorderRadius.circular(AppSpacing.radiusPill),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: const ValueKey('mini_timer_open_button'),
              onTap: onOpenTimer,
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                child: Text(
                  'Open',
                  style: TextStyle(
                    color: AppColors.deepPlum,
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CosmicFloatingNavBar extends StatelessWidget {
  const _CosmicFloatingNavBar({
    required this.selectedIndex,
    required this.isQuickActionsOpen,
    required this.onTabSelected,
    required this.onQuickActionsPressed,
  });

  final int selectedIndex;
  final bool isQuickActionsOpen;
  final ValueChanged<int> onTabSelected;
  final VoidCallback onQuickActionsPressed;

  static const double _barHeight = 64;
  static const double _fabSize = 60;
  static const double _protrusion = 22;

  @override
  Widget build(BuildContext context) {
    final double bottomInset = MediaQuery.paddingOf(context).bottom;

    return SizedBox(
      height: _barHeight + _protrusion + bottomInset,
      child: Stack(
        alignment: Alignment.bottomCenter,
        children: <Widget>[
          Container(
            height: _barHeight + bottomInset,
            padding: EdgeInsets.fromLTRB(12, 10, 12, 10 + bottomInset),
            decoration: BoxDecoration(
              color: AppColors.cardSurface,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(AppSpacing.radiusCard),
              ),
              boxShadow: <BoxShadow>[
                BoxShadow(
                  color: AppColors.cosmicGradientBottom.withValues(alpha: 0.24),
                  blurRadius: 24,
                  offset: const Offset(0, -6),
                ),
              ],
            ),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: _NavPillTab(
                    label: 'Home',
                    isSelected: selectedIndex == 0,
                    onTap: () => onTabSelected(0),
                  ),
                ),
                Expanded(
                  child: _NavPillTab(
                    label: 'Notes',
                    isSelected: selectedIndex == 1,
                    onTap: () => onTabSelected(1),
                  ),
                ),
                const SizedBox(width: _fabSize + 10),
                Expanded(
                  child: _NavPillTab(
                    label: 'Study',
                    isSelected: selectedIndex == 2,
                    onTap: () => onTabSelected(2),
                  ),
                ),
                Expanded(
                  child: _NavPillTab(
                    label: 'Account',
                    isSelected: selectedIndex == 3,
                    onTap: () => onTabSelected(3),
                  ),
                ),
              ],
            ),
          ),
          Positioned(
            top: 0,
            child: _CenterQuickActionButton(
              size: _fabSize,
              isOpen: isQuickActionsOpen,
              onPressed: onQuickActionsPressed,
            ),
          ),
        ],
      ),
    );
  }
}

class _NavPillTab extends StatelessWidget {
  const _NavPillTab({
    required this.label,
    required this.isSelected,
    required this.onTap,
  });

  final String label;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: isSelected,
      label: label,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppSpacing.radiusPill),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOut,
            height: 40,
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: isSelected ? AppColors.primaryPurple : Colors.transparent,
              borderRadius: BorderRadius.circular(AppSpacing.radiusPill),
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                label,
                maxLines: 1,
                style: TextStyle(
                  color: isSelected ? Colors.white : AppColors.mutedPlum,
                  fontSize: 13,
                  fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _CenterQuickActionButton extends StatefulWidget {
  const _CenterQuickActionButton({
    required this.size,
    required this.isOpen,
    required this.onPressed,
  });

  final double size;
  final bool isOpen;
  final VoidCallback onPressed;

  @override
  State<_CenterQuickActionButton> createState() =>
      _CenterQuickActionButtonState();
}

class _CenterQuickActionButtonState extends State<_CenterQuickActionButton> {
  bool _isPressed = false;

  void _setPressed(bool pressed) {
    if (_isPressed == pressed) return;
    setState(() => _isPressed = pressed);
  }

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: 'Quick Actions',
      child: Semantics(
        button: true,
        label: 'Quick Actions',
        child: AnimatedScale(
          scale: _isPressed ? 0.93 : 1.0,
          duration: const Duration(milliseconds: 100),
          curve: Curves.easeOutCubic,
          child: Container(
            width: widget.size,
            height: widget.size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: AppColors.primaryPurple,
              border: Border.all(color: AppColors.cardSurface, width: 4),
              boxShadow: <BoxShadow>[
                BoxShadow(
                  color: AppColors.primaryPurple.withValues(alpha: 0.36),
                  blurRadius: 16,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: Material(
              color: Colors.transparent,
              shape: const CircleBorder(),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                key: const ValueKey('quick_actions_button'),
                onTap: widget.onPressed,
                onHighlightChanged: _setPressed,
                customBorder: const CircleBorder(),
                child: Center(
                  child: AnimatedRotation(
                    key: const ValueKey('quick_actions_icon_rotation'),
                    turns: widget.isOpen ? 0.125 : 0.0,
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOutBack,
                    child: const Icon(
                      Icons.add_rounded,
                      color: Colors.white,
                      size: 30,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
