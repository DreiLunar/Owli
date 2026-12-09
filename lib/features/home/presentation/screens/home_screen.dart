import 'dart:async';
import 'dart:math' as math;

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_typography.dart';
import '../../../../core/widgets/cosmic_widgets.dart';
import '../../../auth/data/auth_repository.dart';
import '../../../flashcards/domain/services/pomodoro_timer_controller.dart';

/// Returns a time-of-day greeting for the given 24-hour clock [hour].
String timeOfDayGreeting(int hour) {
  if (hour < 12) return 'Good morning';
  if (hour < 18) return 'Good afternoon';
  return 'Good evening';
}

/// Preview model for a recent note shown in Home's "Jump back in" section.
class HomeRecentNote {
  const HomeRecentNote({
    required this.title,
    required this.subject,
    required this.editedLabel,
    this.warmAccent = false,
  });

  final String title;
  final String subject;
  final String editedLabel;
  final bool warmAccent;
}

/// Cosmic Purple Home dashboard: greeting + mascot header,
/// "Continue Studying" hero card, "Jump back in" recent note cards, and
/// "Your Progress so far" segmented mastery ring + stat pills.
class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    this.onResumeStudy,
    this.onViewAllNotes,
    this.onSearch,
    this.onOpenStudyTools,
    this.displayName,
    this.activeDeckTitle,
    this.activeDeckCardCount = 12,
    this.recentNotes,
    this.notesCount = 12,
    this.decksCount = 4,
    this.learnedCount = 28,
    this.totalCardsCount = 40,
    this.streakDays = 0,
    this.todayFocusMinutes = 0,
    this.weeklyFocusMinutes = 0,
    this.weeklyFocusGoalMinutes = 120,
    this.showBackground = true,
    this.clock,
  });

  final VoidCallback? onResumeStudy;
  final VoidCallback? onViewAllNotes;
  final VoidCallback? onSearch;
  final VoidCallback? onOpenStudyTools;
  final String? displayName;
  final String? activeDeckTitle;
  final int activeDeckCardCount;
  final List<HomeRecentNote>? recentNotes;
  final int notesCount;
  final int decksCount;
  final int learnedCount;
  final int totalCardsCount;
  final int streakDays;
  final int todayFocusMinutes;
  final int weeklyFocusMinutes;
  final int weeklyFocusGoalMinutes;
  final bool showBackground;
  final DateTime Function()? clock;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  final ValueNotifier<double> _scrollOffsetNotifier = ValueNotifier<double>(
    0.0,
  );
  StreamSubscription<User?>? _userChangesSubscription;
  User? _liveUser;
  late String _greeting;

  static const List<HomeRecentNote> _defaultRecentNotes = <HomeRecentNote>[
    HomeRecentNote(
      title: 'DFA Basics',
      subject: 'Automata',
      editedLabel: 'Edited 2h ago',
      warmAccent: false,
    ),
    HomeRecentNote(
      title: 'Vectors',
      subject: 'Math',
      editedLabel: 'Edited yesterday',
      warmAccent: true,
    ),
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _greeting = _computeGreeting();
    if (Firebase.apps.isNotEmpty) {
      _liveUser = FirebaseAuth.instance.currentUser;
      _userChangesSubscription = FirebaseAuth.instance.userChanges().listen((
        User? user,
      ) {
        if (!mounted) return;
        setState(() {
          _liveUser = user;
        });
      });
      AuthRepository.displayNameListenable.addListener(
        _handleProfileNameChange,
      );
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      final String nextGreeting = _computeGreeting();
      if (nextGreeting != _greeting) {
        setState(() => _greeting = nextGreeting);
      }
    }
  }

  void _handleProfileNameChange() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _userChangesSubscription?.cancel();
    if (Firebase.apps.isNotEmpty) {
      AuthRepository.displayNameListenable.removeListener(
        _handleProfileNameChange,
      );
    }
    _scrollOffsetNotifier.dispose();
    super.dispose();
  }

  String _computeGreeting() {
    final DateTime now = widget.clock?.call() ?? DateTime.now();
    return timeOfDayGreeting(now.hour);
  }

  String _resolveUserName() {
    if (Firebase.apps.isNotEmpty) {
      final User? activeUser = _liveUser ?? FirebaseAuth.instance.currentUser;
      final String? cached = AuthRepository.cachedDisplayNameFor(
        activeUser?.uid,
      );
      if (cached != null && cached.isNotEmpty) {
        return cached;
      }
      final String? firebaseName = activeUser?.displayName?.trim();
      if (firebaseName != null && firebaseName.isNotEmpty) {
        return firebaseName;
      }
    }
    if (widget.displayName != null && widget.displayName!.trim().isNotEmpty) {
      return widget.displayName!.trim();
    }
    if (Firebase.apps.isNotEmpty) {
      final String? email = (_liveUser ?? FirebaseAuth.instance.currentUser)
          ?.email
          ?.trim();
      if (email != null && email.isNotEmpty) {
        return email.split('@').first;
      }
    }
    return 'User';
  }

  @override
  Widget build(BuildContext context) {
    final String greeting = _computeGreeting();
    _greeting = greeting;
    final String userName = _resolveUserName();
    final String deckTitle = widget.activeDeckTitle ?? 'Biology 101';
    final List<HomeRecentNote> visibleNotes =
        widget.recentNotes ?? _defaultRecentNotes;
    final int masteryPercent = widget.totalCardsCount > 0
        ? ((widget.learnedCount / widget.totalCardsCount) * 100).round().clamp(
            0,
            100,
          )
        : 0;

    final Widget scaffold = Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        bottom: false,
        child: NotificationListener<ScrollNotification>(
          onNotification: (ScrollNotification notification) {
            if (widget.showBackground &&
                notification.metrics.axis == Axis.vertical) {
              final double next = notification.metrics.pixels;
              if (_scrollOffsetNotifier.value != next) {
                _scrollOffsetNotifier.value = next;
              }
            }
            return false;
          },
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 116),
            children: <Widget>[
              _HomeHeader(
                greeting: greeting,
                userName: userName,
                streakDays: widget.streakDays,
                onSearch: widget.onSearch,
                onOpenStudyTools: widget.onOpenStudyTools,
              ),
              const SizedBox(height: 12),

              CosmicEntrance(
                index: 0,
                child: _FocusAndStreaksCard(
                  todayFocusMinutes: widget.todayFocusMinutes,
                  weeklyFocusMinutes: widget.weeklyFocusMinutes,
                  weeklyFocusGoalMinutes: widget.weeklyFocusGoalMinutes,
                  onOpenStudyTools: widget.onOpenStudyTools,
                ),
              ),
              const SizedBox(height: 12),

              CosmicEntrance(
                index: 1,
                child: CosmicCard(
                  showBackPlate: true,
                  enableShimmer: true,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 20,
                  ),
                  child: Row(
                    children: <Widget>[
                      CosmicIconBadge(
                        icon: Icons.style_rounded,
                        tone: CosmicBadgeTone.violet,
                        size: 46,
                        iconSize: 22,
                        borderRadius: BorderRadius.circular(15),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            const Text(
                              'Continue Studying',
                              style: TextStyle(
                                color: AppColors.mutedPlum,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              deckTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: AppColors.deepPlum,
                                fontSize: 22,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.3,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              '${widget.activeDeckCardCount} cards',
                              style: const TextStyle(
                                color: AppColors.mutedPlum,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      ElevatedButton(
                        key: const ValueKey('home_resume_button'),
                        onPressed: widget.onResumeStudy,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.primaryPurple,
                          foregroundColor: Colors.white,
                          minimumSize: const Size(98, 46),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 12,
                          ),
                          shape: const StadiumBorder(),
                        ),
                        child: const Text(
                          'Resume',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 22),

              Row(
                children: <Widget>[
                  const Expanded(
                    child: Text(
                      'Jump back in',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 19,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  TextButton(
                    key: const ValueKey('home_view_all_notes_button'),
                    onPressed: widget.onViewAllNotes,
                    style: TextButton.styleFrom(
                      foregroundColor: Colors.white.withValues(alpha: 0.92),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: const Text(
                      'View All',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (visibleNotes.isEmpty)
                CosmicEntrance(
                  index: 1,
                  child: CosmicCard(
                    showBackPlate: false,
                    padding: const EdgeInsets.all(20),
                    onTap: widget.onViewAllNotes,
                    child: Row(
                      children: <Widget>[
                        CosmicIconBadge(
                          icon: Icons.description_outlined,
                          tone: CosmicBadgeTone.violet,
                          size: 42,
                          iconSize: 20,
                          borderRadius: BorderRadius.circular(13),
                        ),
                        const SizedBox(width: 12),
                        const Expanded(
                          child: Text(
                            'No notes yet. Tap View All to write your first note.',
                            style: TextStyle(
                              color: AppColors.mutedPlum,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              else
                Row(
                  children: <Widget>[
                    Expanded(
                      child: CosmicEntrance(
                        index: 1,
                        child: _RecentNoteTile(
                          note: visibleNotes.first,
                          onTap: widget.onViewAllNotes,
                        ),
                      ),
                    ),
                    if (visibleNotes.length > 1) ...<Widget>[
                      const SizedBox(width: 12),
                      Expanded(
                        child: CosmicEntrance(
                          index: 2,
                          child: _RecentNoteTile(
                            note: visibleNotes[1],
                            onTap: widget.onViewAllNotes,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              const SizedBox(height: 18),

              CosmicEntrance(
                index: 3,
                child: CosmicCard(
                  showBackPlate: false,
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      const Text(
                        'Your Progress so far',
                        style: TextStyle(
                          color: AppColors.deepPlum,
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 18),
                      Row(
                        children: <Widget>[
                          _SegmentedMasteryRing(
                            percent: masteryPercent,
                            size: 122,
                          ),
                          const SizedBox(width: 18),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: <Widget>[
                                _ProgressStatPill(
                                  value: '${widget.notesCount}',
                                  label: 'Notes',
                                  backgroundColor: AppColors.softLavender,
                                  valueColor: const Color(0xFF4C1D95),
                                  labelColor: const Color(0xFF4C1D95),
                                ),
                                const SizedBox(height: 8),
                                _ProgressStatPill(
                                  value: '${widget.decksCount}',
                                  label: 'Decks',
                                  backgroundColor: AppColors.primaryPurple,
                                  valueColor: Colors.white,
                                  labelColor: Colors.white,
                                ),
                                const SizedBox(height: 8),
                                _ProgressStatPill(
                                  value: '${widget.learnedCount}',
                                  label: 'Learned',
                                  backgroundColor: AppColors.warmCream,
                                  valueColor: AppColors.warmCreamForeground,
                                  labelColor: AppColors.warmCreamForeground,
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  '${widget.learnedCount} / ${widget.totalCardsCount} Cards mastered',
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    color: AppColors.mutedPlum,
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    if (!widget.showBackground) {
      return scaffold;
    }

    return ValueListenableBuilder<double>(
      valueListenable: _scrollOffsetNotifier,
      builder: (BuildContext context, double scrollOffset, Widget? child) {
        return CosmicBackground(scrollOffset: scrollOffset, child: child!);
      },
      child: scaffold,
    );
  }
}

class _HomeHeader extends StatelessWidget {
  const _HomeHeader({
    required this.greeting,
    required this.userName,
    required this.streakDays,
    this.onSearch,
    this.onOpenStudyTools,
  });

  final String greeting;
  final String userName;
  final int streakDays;
  final VoidCallback? onSearch;
  final VoidCallback? onOpenStudyTools;

  @override
  Widget build(BuildContext context) {
    final String streakLabel = streakDays > 0
        ? '🔥 ${streakDays}d streak'
        : '🔥 Start streak';

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                '$greeting,',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 30,
                  fontWeight: FontWeight.w800,
                  height: 1.15,
                  letterSpacing: -0.4,
                ),
              ),
              Text(
                '$userName!',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 30,
                  fontWeight: FontWeight.w800,
                  height: 1.15,
                  letterSpacing: -0.4,
                ),
              ),
              const SizedBox(height: 10),
              Semantics(
                button: true,
                label: 'Open Pomodoro and study streaks',
                child: GestureDetector(
                  key: const ValueKey('home_streak_pill'),
                  onTap: onOpenStudyTools,
                  child: FloatingTagPill(
                    label: streakLabel,
                    dotColor: AppColors.warmGold,
                    backgroundColor: AppColors.warmCream,
                    textColor: AppColors.warmCreamForeground,
                    tiltDegrees: -1.5,
                  ),
                ),
              ),
            ],
          ),
        ),
        if (onSearch != null)
          IconButton(
            tooltip: 'Search notes, decks, and cards',
            onPressed: onSearch,
            icon: const Icon(Icons.search_rounded, color: Colors.white),
          ),
        const SizedBox(width: 4),
        SizedBox(
          width: 122,
          height: 106,
          child: Stack(
            alignment: Alignment.center,
            clipBehavior: Clip.none,
            children: <Widget>[
              const OwliMascotBadge.header(),
              Positioned(
                left: -14,
                top: 10,
                child: _TinyHeaderPill(
                  label: 'Keep it up!',
                  dotColor: AppColors.goldAccent,
                  tiltDegrees: -3.0,
                ),
              ),
              Positioned(
                right: -6,
                bottom: 4,
                child: _TinyHeaderPill(
                  label: 'Time to study',
                  dotColor: AppColors.cosmicAqua,
                  tiltDegrees: 3.0,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _FocusAndStreaksCard extends StatelessWidget {
  const _FocusAndStreaksCard({
    required this.todayFocusMinutes,
    required this.weeklyFocusMinutes,
    required this.weeklyFocusGoalMinutes,
    this.onOpenStudyTools,
  });

  final int todayFocusMinutes;
  final int weeklyFocusMinutes;
  final int weeklyFocusGoalMinutes;
  final VoidCallback? onOpenStudyTools;

  @override
  Widget build(BuildContext context) {
    final PomodoroTimerController controller = PomodoroTimerController.instance;

    return AnimatedBuilder(
      animation: controller,
      builder: (BuildContext context, Widget? _) {
        final bool isActive = controller.isActive;
        final bool isRunning = controller.isRunning;
        final bool isBreak = controller.isBreak;
        final double goalProgress = weeklyFocusGoalMinutes > 0
            ? (weeklyFocusMinutes / weeklyFocusGoalMinutes).clamp(0.0, 1.0)
            : 0.0;
        final Color phaseAccent = isBreak
            ? const Color(0xFF0891B2)
            : AppColors.primaryPurple;

        return CosmicCard(
          key: const ValueKey('home_focus_card'),
          showBackPlate: false,
          borderRadius: 24,
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  CosmicIconBadge(
                    icon: isBreak ? Icons.coffee_rounded : Icons.timer_rounded,
                    tone: isBreak
                        ? CosmicBadgeTone.aqua
                        : CosmicBadgeTone.amber,
                    size: 38,
                    iconSize: 19,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          'Focus & Streaks',
                          style: AppTypography.cardTitle().copyWith(
                            fontSize: 15.5,
                          ),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          '$todayFocusMinutes min today',
                          style: AppTypography.caption(
                            color: AppColors.mutedPlum,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (isActive)
                    Container(
                      key: const ValueKey('home_focus_live_countdown'),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 11,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: isBreak
                            ? const Color(0xFFE0FAFE)
                            : AppColors.softLavender,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Container(
                            width: 7,
                            height: 7,
                            decoration: BoxDecoration(
                              color: isRunning
                                  ? phaseAccent
                                  : AppColors.warmGold,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            controller.formattedTime,
                            style: TextStyle(
                              color: phaseAccent,
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ],
                      ),
                    )
                  else
                    Text(
                      weeklyFocusGoalMinutes > 0
                          ? '$weeklyFocusMinutes / $weeklyFocusGoalMinutes min wk'
                          : '$weeklyFocusMinutes min wk',
                      style: AppTypography.caption(
                        color: AppColors.primaryPurple,
                      ).copyWith(fontWeight: FontWeight.w700),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: LinearProgressIndicator(
                  key: const ValueKey('home_focus_goal_progress'),
                  value: goalProgress,
                  minHeight: 7,
                  backgroundColor: AppColors.softLavender,
                  valueColor: const AlwaysStoppedAnimation<Color>(
                    AppColors.brightAqua,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              if (!isActive)
                FilledButton.icon(
                  key: const ValueKey('home_start_focus_button'),
                  onPressed: () => controller.start(),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.primaryPurple,
                    foregroundColor: Colors.white,
                    minimumSize: const Size(double.infinity, 42),
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    shape: const StadiumBorder(),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  icon: const Icon(Icons.play_arrow_rounded, size: 20),
                  label: Text(
                    'Start ${controller.selectedFocusMinutes}m Focus',
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                )
              else
                Row(
                  children: <Widget>[
                    OutlinedButton.icon(
                      key: const ValueKey('home_focus_toggle_button'),
                      onPressed: controller.togglePauseResume,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.deepPlum,
                        backgroundColor: AppColors.softLavender,
                        side: const BorderSide(color: AppColors.lavenderBorder),
                        minimumSize: const Size(0, 40),
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        shape: const StadiumBorder(),
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      icon: Icon(
                        isRunning
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        size: 18,
                      ),
                      label: Text(
                        isRunning ? 'Pause' : 'Resume',
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: FilledButton.icon(
                        key: const ValueKey('home_open_timer_button'),
                        onPressed: onOpenStudyTools,
                        style: FilledButton.styleFrom(
                          backgroundColor: phaseAccent,
                          foregroundColor: Colors.white,
                          minimumSize: const Size(0, 40),
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          shape: const StadiumBorder(),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        icon: const Icon(Icons.open_in_new_rounded, size: 17),
                        label: const Text(
                          'Open Timer',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
            ],
          ),
        );
      },
    );
  }
}

class _TinyHeaderPill extends StatelessWidget {
  const _TinyHeaderPill({
    required this.label,
    required this.dotColor,
    required this.tiltDegrees,
  });

  final String label;
  final Color dotColor;
  final double tiltDegrees;

  @override
  Widget build(BuildContext context) {
    return Transform.scale(
      scale: 0.72,
      child: FloatingTagPill(
        label: label,
        dotColor: dotColor,
        tiltDegrees: tiltDegrees,
      ),
    );
  }
}

class _RecentNoteTile extends StatelessWidget {
  const _RecentNoteTile({required this.note, this.onTap});

  final HomeRecentNote note;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return CosmicCard(
      showBackPlate: false,
      borderRadius: 24,
      padding: const EdgeInsets.all(14),
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              CosmicIconBadge(
                icon: Icons.description_outlined,
                tone: note.warmAccent
                    ? CosmicBadgeTone.amber
                    : CosmicBadgeTone.violet,
                size: 40,
                iconSize: 19,
                borderRadius: BorderRadius.circular(13),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      note.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AppColors.deepPlum,
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      note.subject,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AppColors.primaryPurple,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            note.editedLabel,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: AppColors.mutedPlum,
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _ProgressStatPill extends StatelessWidget {
  const _ProgressStatPill({
    required this.value,
    required this.label,
    required this.backgroundColor,
    required this.valueColor,
    required this.labelColor,
  });

  final String value;
  final String label;
  final Color backgroundColor;
  final Color valueColor;
  final Color labelColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
      decoration: BoxDecoration(
        color: backgroundColor,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: <Widget>[
          SizedBox(
            width: 38,
            child: Text(
              value,
              style: TextStyle(
                color: valueColor,
                fontSize: 20,
                fontWeight: FontWeight.w800,
                height: 1.1,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                color: labelColor,
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SegmentedMasteryRing extends StatefulWidget {
  const _SegmentedMasteryRing({required this.percent, required this.size});

  final int percent;
  final double size;

  @override
  State<_SegmentedMasteryRing> createState() => _SegmentedMasteryRingState();
}

class _SegmentedMasteryRingState extends State<_SegmentedMasteryRing>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final CurvedAnimation _curvedAnimation;
  late Tween<double> _percentTween;

  double get _clampedTarget => widget.percent.clamp(0, 100).toDouble();

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 700),
    );
    _curvedAnimation = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic,
    );
    _percentTween = Tween<double>(begin: 0.0, end: _clampedTarget);
    _controller.forward();
  }

  @override
  void didUpdateWidget(covariant _SegmentedMasteryRing oldWidget) {
    super.didUpdateWidget(oldWidget);
    final double oldTarget = oldWidget.percent.clamp(0, 100).toDouble();
    final double newTarget = _clampedTarget;
    if (oldTarget != newTarget) {
      final double currentValue = _percentTween.evaluate(_curvedAnimation);
      _percentTween = Tween<double>(begin: currentValue, end: newTarget);
      _controller.forward(from: 0.0);
    }
  }

  @override
  void dispose() {
    _curvedAnimation.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _curvedAnimation,
      builder: (BuildContext context, Widget? _) {
        final double animatedPercent = _percentTween.evaluate(_curvedAnimation);
        final double progress = (animatedPercent / 100.0).clamp(0.0, 1.0);
        final int displayedPercent = animatedPercent.round().clamp(0, 100);

        return SizedBox(
          width: widget.size,
          height: widget.size,
          child: Stack(
            alignment: Alignment.center,
            children: <Widget>[
              CustomPaint(
                size: Size.square(widget.size),
                painter: _MasteryRingPainter(progress: progress),
              ),
              Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    '$displayedPercent%',
                    style: const TextStyle(
                      color: AppColors.deepPlum,
                      fontSize: 24,
                      fontWeight: FontWeight.w800,
                      height: 1.05,
                    ),
                  ),
                  const SizedBox(height: 2),
                  const Text(
                    'mastered',
                    style: TextStyle(
                      color: AppColors.mutedPlum,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}

class _MasteryRingPainter extends CustomPainter {
  const _MasteryRingPainter({required this.progress});

  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    const double strokeWidth = 14;
    final Rect rect = Offset.zero & size;
    final Rect arcRect = rect.deflate(strokeWidth / 2);

    final Paint trackPaint = Paint()
      ..color = AppColors.softLavender
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;

    canvas.drawOval(arcRect, trackPaint);

    if (progress <= 0) return;

    const int segmentCount = 4;
    const double fullSweep = math.pi * 2;
    const double gapAngle = 0.42;
    const double segmentSweep = (fullSweep / segmentCount) - gapAngle;

    final double totalActiveAngle =
        (progress.clamp(0.0, 1.0)) * (segmentSweep * segmentCount);
    double remaining = totalActiveAngle;

    final Paint activePaint = Paint()
      ..color = AppColors.primaryPurple
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;

    for (int i = 0; i < segmentCount && remaining > 0; i++) {
      final double startAngle =
          -math.pi / 2 + (i * (fullSweep / segmentCount)) - (segmentSweep / 2);
      final double drawSweep = math.min(segmentSweep, remaining);
      canvas.drawArc(arcRect, startAngle, drawSweep, false, activePaint);
      remaining -= drawSweep;
    }
  }

  @override
  bool shouldRepaint(covariant _MasteryRingPainter oldDelegate) {
    return oldDelegate.progress != progress;
  }
}
