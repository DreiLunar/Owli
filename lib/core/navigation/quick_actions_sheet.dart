import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../features/flashcards/data/services/mock_flashcard_generator_service.dart';
import '../../features/flashcards/domain/services/flashcard_generator_service.dart';
import '../../features/notes/domain/models/note_item.dart';
import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import '../widgets/cosmic_icon_badge.dart';
import '../widgets/cosmic_motion.dart';
import '../widgets/owli_mascot_badge.dart';

/// MVP quick-creation destinations offered inside [QuickActionsSheet].
enum QuickActionType { newNote, newDeck, newSubject, focusTimer }

/// Outcome returned when [QuickActionsSheet] completes an action.
sealed class QuickActionsSheetResult {
  const QuickActionsSheetResult();
}

/// Returned when the user taps one of the 3 Instant Shortcut tiles.
class QuickActionShortcutResult extends QuickActionsSheetResult {
  const QuickActionShortcutResult(this.action);

  final QuickActionType action;
}

/// Returned when Owli AI finishes generating flashcard drafts from a note.
class GeneratedFlashcardsResult extends QuickActionsSheetResult {
  const GeneratedFlashcardsResult({
    required this.sourceNote,
    required this.drafts,
  });

  final NoteItem sourceNote;
  final List<GeneratedFlashcardDraft> drafts;
}

/// Returned when the user opens AI summary, quiz, or reviewer tools for a note.
class AiStudyRequestedResult extends QuickActionsSheetResult {
  const AiStudyRequestedResult(this.sourceNote);

  final NoteItem sourceNote;
}

/// Presents [QuickActionsSheet] over a dimmed cosmic scrim and resolves to a
/// [QuickActionsSheetResult], or `null` if dismissed.
Future<QuickActionsSheetResult?> showQuickActionsSheet(
  BuildContext context, {
  List<NoteItem> availableNotes = const <NoteItem>[],
  FlashcardGeneratorService? generatorService,
}) {
  return showModalBottomSheet<QuickActionsSheetResult>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: const Color(0xFF140933).withValues(alpha: 0.72),
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => QuickActionsSheet(
      availableNotes: availableNotes,
      generatorService: generatorService,
    ),
  );
}

/// Cosmic Purple white bottom sheet combining the 3 instant shortcuts
/// (`+ New Note`, `+ New Deck`, `+ New Subject`) with the
/// `"Owli AI · Generate from Note"` flashcard generator section.
class QuickActionsSheet extends StatefulWidget {
  const QuickActionsSheet({
    super.key,
    this.availableNotes = const <NoteItem>[],
    this.generatorService,
    this.onActionSelected,
    this.onFlashcardsGenerated,
    this.enableAmbientMotion,
  });

  /// Saved notes offered in the Owli AI note selector.
  final List<NoteItem> availableNotes;

  /// Service used to transform a selected note into flashcard drafts.
  /// Defaults to [MockFlashcardGeneratorService] when omitted.
  final FlashcardGeneratorService? generatorService;

  /// Optional callback invoked when a shortcut is tapped. When omitted, the
  /// sheet pops with a [QuickActionShortcutResult].
  final ValueChanged<QuickActionType>? onActionSelected;

  /// Optional callback invoked when AI generation succeeds. When omitted, the
  /// sheet pops with a [GeneratedFlashcardsResult].
  final ValueChanged<GeneratedFlashcardsResult>? onFlashcardsGenerated;

  /// Optional override for the continuous cosmic aura & orbiting sparkles loop.
  /// Defaults to `false` inside `TestWidgetsFlutterBinding` so `pumpAndSettle()`
  /// finishes immediately, and `true` on real devices.
  final bool? enableAmbientMotion;

  @override
  State<QuickActionsSheet> createState() => _QuickActionsSheetState();
}

class _QuickActionsSheetState extends State<QuickActionsSheet>
    with TickerProviderStateMixin {
  static const double _badgeSize = 78;
  static const double _badgeOverlap = _badgeSize / 2;
  static const double _auraCanvasSize = 152;

  static const int _entranceDelayMs = 140;
  static const int _entranceActiveMs = 650;
  static const int _entranceTotalMs = _entranceDelayMs + _entranceActiveMs;
  static const Duration _ambientPeriod = Duration(milliseconds: 3200);

  final GlobalKey _noteSelectorKey = GlobalKey();

  late final AnimationController _entranceController;
  late final CurvedAnimation _entranceActiveWindow;
  late final CurvedAnimation _entranceOpacity;
  late final Animation<double> _entranceScale;
  late final Animation<double> _bounceOffsetY;
  late final Animation<double> _wiggleAngleRad;

  late final AnimationController _flareController;
  late final CurvedAnimation _flareAnimation;

  AnimationController? _ambientController;
  QuickActionType? _pressedAction;

  NoteItem? _selectedNote;
  int? _selectedCardCount;
  bool _isNoteMenuOpen = false;
  bool _isGenerating = false;
  String? _generationError;

  FlashcardGeneratorService get _generatorService =>
      widget.generatorService ?? const MockFlashcardGeneratorService();

  @override
  void initState() {
    super.initState();
    const double startFraction = _entranceDelayMs / _entranceTotalMs;

    _entranceController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: _entranceTotalMs),
    );

    _entranceActiveWindow = CurvedAnimation(
      parent: _entranceController,
      curve: const Interval(startFraction, 1.0),
    );

    _entranceOpacity = CurvedAnimation(
      parent: _entranceController,
      curve: const Interval(
        startFraction,
        (_entranceDelayMs + 130) / _entranceTotalMs,
        curve: Curves.easeOut,
      ),
    );

    _entranceScale = TweenSequence<double>(<TweenSequenceItem<double>>[
      TweenSequenceItem<double>(
        tween: Tween<double>(
          begin: 0.6,
          end: 1.12,
        ).chain(CurveTween(curve: Curves.easeOutBack)),
        weight: 48,
      ),
      TweenSequenceItem<double>(
        tween: Tween<double>(
          begin: 1.12,
          end: 1.0,
        ).chain(CurveTween(curve: Curves.easeOutCubic)),
        weight: 52,
      ),
    ]).animate(_entranceActiveWindow);

    _bounceOffsetY = TweenSequence<double>(<TweenSequenceItem<double>>[
      TweenSequenceItem<double>(
        tween: Tween<double>(
          begin: 0.0,
          end: -18.0,
        ).chain(CurveTween(curve: Curves.easeOutCubic)),
        weight: 36,
      ),
      TweenSequenceItem<double>(
        tween: Tween<double>(
          begin: -18.0,
          end: 3.0,
        ).chain(CurveTween(curve: Curves.easeInOutCubic)),
        weight: 34,
      ),
      TweenSequenceItem<double>(
        tween: Tween<double>(
          begin: 3.0,
          end: 0.0,
        ).chain(CurveTween(curve: Curves.easeOutBack)),
        weight: 30,
      ),
    ]).animate(_entranceActiveWindow);

    const double degToRad = math.pi / 180.0;
    _wiggleAngleRad = TweenSequence<double>(<TweenSequenceItem<double>>[
      TweenSequenceItem<double>(
        tween: Tween<double>(
          begin: 0.0,
          end: -10.0 * degToRad,
        ).chain(CurveTween(curve: Curves.easeOutCubic)),
        weight: 22,
      ),
      TweenSequenceItem<double>(
        tween: Tween<double>(
          begin: -10.0 * degToRad,
          end: 8.0 * degToRad,
        ).chain(CurveTween(curve: Curves.easeInOutCubic)),
        weight: 28,
      ),
      TweenSequenceItem<double>(
        tween: Tween<double>(
          begin: 8.0 * degToRad,
          end: -4.0 * degToRad,
        ).chain(CurveTween(curve: Curves.easeInOutCubic)),
        weight: 26,
      ),
      TweenSequenceItem<double>(
        tween: Tween<double>(
          begin: -4.0 * degToRad,
          end: 0.0,
        ).chain(CurveTween(curve: Curves.easeOutBack)),
        weight: 24,
      ),
    ]).animate(_entranceActiveWindow);

    _flareController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 160),
    );
    _flareAnimation = CurvedAnimation(
      parent: _flareController,
      curve: Curves.easeOutCubic,
    );

    _entranceController.forward();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncAmbientController();
  }

  @override
  void didUpdateWidget(covariant QuickActionsSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enableAmbientMotion != widget.enableAmbientMotion) {
      _syncAmbientController();
    }
    if (_selectedNote != null &&
        !widget.availableNotes.any((NoteItem n) => n.id == _selectedNote!.id)) {
      _selectedNote = null;
    }
  }

  void _syncAmbientController() {
    final bool shouldAnimate = shouldRunCosmicAmbientMotion(
      context,
      enableAmbientMotion: widget.enableAmbientMotion,
    );

    if (shouldAnimate) {
      _ambientController ??= AnimationController(
        vsync: this,
        duration: _ambientPeriod,
      );
      if (!_ambientController!.isAnimating) {
        _ambientController!.value = cosmicAmbientPhase(_ambientPeriod);
        _ambientController!.repeat();
      }
    } else if (_ambientController != null) {
      _ambientController!.stop(canceled: false);
    }
  }

  @override
  void dispose() {
    _ambientController?.dispose();
    _flareAnimation.dispose();
    _flareController.dispose();
    _entranceOpacity.dispose();
    _entranceActiveWindow.dispose();
    _entranceController.dispose();
    super.dispose();
  }

  void _select(BuildContext context, QuickActionType action) {
    if (_isGenerating) return;
    if (widget.onActionSelected != null) {
      widget.onActionSelected!(action);
      return;
    }
    Navigator.of(context).pop(QuickActionShortcutResult(action));
  }

  void _onTileHighlightChanged(QuickActionType action, bool highlighted) {
    if (_isGenerating) return;
    if (highlighted) {
      if (_pressedAction != action) {
        setState(() => _pressedAction = action);
      }
      _flareController.forward();
    } else if (_pressedAction == action) {
      setState(() => _pressedAction = null);
      _flareController.reverse();
    }
  }

  Future<void> _openNotePicker() async {
    if (_isGenerating || widget.availableNotes.isEmpty) return;

    Rect? triggerRect;
    final RenderObject? renderObject = _noteSelectorKey.currentContext
        ?.findRenderObject();
    if (renderObject is RenderBox && renderObject.hasSize) {
      final Offset topLeft = renderObject.localToGlobal(Offset.zero);
      triggerRect = topLeft & renderObject.size;
    }

    setState(() => _isNoteMenuOpen = true);
    NoteItem? picked;
    try {
      picked = await showGeneralDialog<NoteItem>(
        context: context,
        barrierDismissible: true,
        barrierLabel: 'Dismiss saved note picker',
        barrierColor: const Color(0xFF140933).withValues(alpha: 0.42),
        transitionDuration: const Duration(milliseconds: 220),
        pageBuilder:
            (
              BuildContext dialogContext,
              Animation<double> animation,
              Animation<double> secondaryAnimation,
            ) {
              return _SavedNotePickerMenuDialog(
                notes: widget.availableNotes,
                selectedNoteId: _selectedNote?.id,
                triggerRect: triggerRect,
              );
            },
        transitionBuilder:
            (
              BuildContext dialogContext,
              Animation<double> animation,
              Animation<double> secondaryAnimation,
              Widget child,
            ) {
              final Animation<double> curved = CurvedAnimation(
                parent: animation,
                curve: Curves.easeOutCubic,
              );
              return FadeTransition(
                opacity: curved,
                child: ScaleTransition(
                  scale: Tween<double>(begin: 0.94, end: 1.0).animate(curved),
                  alignment: Alignment.bottomCenter,
                  child: child,
                ),
              );
            },
      );
    } finally {
      if (mounted) {
        setState(() => _isNoteMenuOpen = false);
      }
    }

    if (!mounted || picked == null) return;
    setState(() {
      _selectedNote = picked;
      _generationError = null;
    });
  }

  Future<void> _generateFlashcards() async {
    final NoteItem? note = _selectedNote;
    if (note == null || _isGenerating) return;

    setState(() {
      _isGenerating = true;
      _generationError = null;
    });
    _flareController.forward();

    try {
      final List<GeneratedFlashcardDraft> drafts = await _generatorService
          .generateFromNote(
            noteId: note.id,
            noteTitle: note.title,
            noteBody: note.body,
            maxCards: _selectedCardCount,
          );

      if (!mounted) return;
      if (drafts.isEmpty) {
        throw StateError('No flashcards could be generated from this note.');
      }

      final GeneratedFlashcardsResult result = GeneratedFlashcardsResult(
        sourceNote: note,
        drafts: drafts,
      );

      if (widget.onFlashcardsGenerated != null) {
        setState(() => _isGenerating = false);
        _flareController.reverse();
        widget.onFlashcardsGenerated!(result);
        return;
      }

      Navigator.of(context).pop(result);
    } catch (error) {
      debugPrint('Owli AI generation failed: ${error.runtimeType}');
      if (!mounted) return;
      _flareController.reverse();
      setState(() {
        _isGenerating = false;
        _generationError = error is FlashcardGenerationException
            ? error.message
            : 'Owli could not generate flashcards right now. Please try again.';
      });
    }
  }

  double get _reactionTurns {
    return switch (_pressedAction) {
      QuickActionType.newNote => -8.0 / 360.0,
      QuickActionType.newDeck => 0.0,
      QuickActionType.newSubject => 8.0 / 360.0,
      QuickActionType.focusTimer => 0.0,
      null => 0.0,
    };
  }

  double get _reactionScale =>
      (_pressedAction != null || _isGenerating) ? 1.10 : 1.0;

  @override
  Widget build(BuildContext context) {
    final Listenable mascotMotion = _ambientController != null
        ? Listenable.merge(<Listenable>[
            _entranceController,
            _ambientController!,
          ])
        : _entranceController;

    final Listenable auraRepaint = _ambientController != null
        ? Listenable.merge(<Listenable>[_ambientController!, _flareAnimation])
        : _flareAnimation;

    final bool hasNotes = widget.availableNotes.isNotEmpty;
    final String selectorText = !hasNotes
        ? 'No saved notes yet'
        : (_selectedNote?.title ?? 'Select a saved note...');

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        clipBehavior: Clip.none,
        padding: const EdgeInsets.fromLTRB(18, 20, 18, 20),
        child: Stack(
          alignment: Alignment.topCenter,
          clipBehavior: Clip.none,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.only(top: _badgeOverlap),
              child: CosmicModalEntrance(
                child: Container(
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: AppColors.cardSurface,
                    borderRadius: BorderRadius.circular(AppSpacing.radiusCard),
                    boxShadow: <BoxShadow>[
                      BoxShadow(
                        color: AppColors.cosmicGradientBottom.withValues(
                          alpha: 0.34,
                        ),
                        blurRadius: 32,
                        offset: const Offset(0, 12),
                      ),
                    ],
                  ),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(18, 14, 18, 22),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        SizedBox(
                          height: 38,
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: IconButton(
                              key: const ValueKey('quick_actions_close_button'),
                              tooltip: 'Close',
                              onPressed: _isGenerating
                                  ? null
                                  : () => Navigator.of(context).pop(),
                              style: IconButton.styleFrom(
                                backgroundColor: AppColors.softLavender,
                                foregroundColor: AppColors.deepPlum,
                                fixedSize: const Size(38, 38),
                                padding: EdgeInsets.zero,
                              ),
                              icon: const Icon(Icons.close_rounded, size: 20),
                            ),
                          ),
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          'Quick Actions & Owli AI',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: AppColors.deepPlum,
                            fontSize: 21,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.2,
                          ),
                        ),
                        const SizedBox(height: 16),
                        const Text(
                          'Instant Shortcuts',
                          style: TextStyle(
                            color: AppColors.mutedPlum,
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: <Widget>[
                            Expanded(
                              child: _ShortcutCard(
                                key: const ValueKey('quick_action_new_note'),
                                label: '+ New Note',
                                backgroundColor: AppColors.softLavender,
                                badgeTone: CosmicBadgeTone.violet,
                                textColor: AppColors.deepPlum,
                                icon: Icons.description_outlined,
                                onHighlightChanged: (bool pressed) =>
                                    _onTileHighlightChanged(
                                      QuickActionType.newNote,
                                      pressed,
                                    ),
                                onTap: () =>
                                    _select(context, QuickActionType.newNote),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: _ShortcutCard(
                                key: const ValueKey('quick_action_new_deck'),
                                label: '+ New Deck',
                                backgroundColor: AppColors.primaryPurple,
                                badgeTone: CosmicBadgeTone.aqua,
                                textColor: Colors.white,
                                icon: Icons.filter_none_rounded,
                                onHighlightChanged: (bool pressed) =>
                                    _onTileHighlightChanged(
                                      QuickActionType.newDeck,
                                      pressed,
                                    ),
                                onTap: () =>
                                    _select(context, QuickActionType.newDeck),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: _ShortcutCard(
                                key: const ValueKey('quick_action_new_subject'),
                                label: '+ New Subject',
                                backgroundColor: AppColors.warmCream,
                                badgeTone: CosmicBadgeTone.amber,
                                textColor: AppColors.warmCreamForeground,
                                icon: Icons.folder_outlined,
                                onHighlightChanged: (bool pressed) =>
                                    _onTileHighlightChanged(
                                      QuickActionType.newSubject,
                                      pressed,
                                    ),
                                onTap: () => _select(
                                  context,
                                  QuickActionType.newSubject,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        _FocusTimerShortcutTile(
                          key: const ValueKey('quick_action_focus_timer'),
                          onHighlightChanged: (bool pressed) =>
                              _onTileHighlightChanged(
                                QuickActionType.focusTimer,
                                pressed,
                              ),
                          onTap: () =>
                              _select(context, QuickActionType.focusTimer),
                        ),
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 8),
                          child: Divider(
                            color: AppColors.lavenderBorder,
                            height: 1,
                            thickness: 1.2,
                          ),
                        ),
                        Row(
                          children: <Widget>[
                            CosmicIconBadge(
                              icon: Icons.auto_awesome_rounded,
                              tone: CosmicBadgeTone.rose,
                              size: 24,
                              iconSize: 13.5,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            const SizedBox(width: 8),
                            const Expanded(
                              child: Text(
                                'Owli AI · Generate from Note',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: AppColors.deepPlum,
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Material(
                          key: _noteSelectorKey,
                          color: AppColors.softLavender,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(
                              AppSpacing.radiusInput,
                            ),
                            side: BorderSide(
                              color: _isNoteMenuOpen
                                  ? AppColors.primaryPurple
                                  : AppColors.lavenderBorder,
                              width: _isNoteMenuOpen ? 1.6 : 1.2,
                            ),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            key: const ValueKey('ai_note_selector'),
                            onTap: (hasNotes && !_isGenerating)
                                ? _openNotePicker
                                : null,
                            borderRadius: BorderRadius.circular(
                              AppSpacing.radiusInput,
                            ),
                            child: SizedBox(
                              height: 52,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                ),
                                child: Row(
                                  children: <Widget>[
                                    Icon(
                                      Icons.description_outlined,
                                      color: hasNotes
                                          ? AppColors.primaryPurple
                                          : AppColors.mutedPlum.withValues(
                                              alpha: 0.55,
                                            ),
                                      size: 20,
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Text(
                                        selectorText,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: _selectedNote != null
                                              ? AppColors.deepPlum
                                              : AppColors.mutedPlum.withValues(
                                                  alpha: hasNotes ? 0.85 : 0.60,
                                                ),
                                          fontSize: 14.5,
                                          fontWeight: _selectedNote != null
                                              ? FontWeight.w700
                                              : FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    AnimatedRotation(
                                      turns: _isNoteMenuOpen ? 0.5 : 0.0,
                                      duration: const Duration(
                                        milliseconds: 200,
                                      ),
                                      curve: Curves.easeOutCubic,
                                      child: Icon(
                                        Icons.keyboard_arrow_down_rounded,
                                        color: hasNotes
                                            ? AppColors.primaryPurple
                                            : AppColors.mutedPlum.withValues(
                                                alpha: 0.45,
                                              ),
                                        size: 22,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: <Widget>[
                            const Text(
                              'Cards',
                              style: TextStyle(
                                color: AppColors.mutedPlum,
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                child: Row(
                                  children: FlashcardGeneratorService
                                      .cardCountOptions
                                      .map((int? option) {
                                        final bool selected =
                                            _selectedCardCount == option;
                                        final String label = option == null
                                            ? 'Auto'
                                            : '$option';
                                        return Padding(
                                          padding: const EdgeInsets.only(
                                            right: 6,
                                          ),
                                          child: Material(
                                            color: selected
                                                ? AppColors.cosmicViolet
                                                : AppColors.softLavender,
                                            shape: StadiumBorder(
                                              side: BorderSide(
                                                color: selected
                                                    ? AppColors.cosmicViolet
                                                    : AppColors.lavenderBorder,
                                              ),
                                            ),
                                            clipBehavior: Clip.antiAlias,
                                            child: InkWell(
                                              key: ValueKey(
                                                option == null
                                                    ? 'ai_card_count_auto'
                                                    : 'ai_card_count_$option',
                                              ),
                                              onTap: _isGenerating
                                                  ? null
                                                  : () {
                                                      setState(() {
                                                        _selectedCardCount =
                                                            option;
                                                        _generationError = null;
                                                      });
                                                    },
                                              child: Padding(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 11,
                                                      vertical: 5,
                                                    ),
                                                child: Text(
                                                  label,
                                                  style: TextStyle(
                                                    color: selected
                                                        ? Colors.white
                                                        : AppColors.deepPlum,
                                                    fontSize: 12,
                                                    fontWeight: FontWeight.w700,
                                                    height: 1.1,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        );
                                      })
                                      .toList(growable: false),
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (_generationError != null) ...<Widget>[
                          const SizedBox(height: 10),
                          Container(
                            key: const ValueKey('ai_generation_error'),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 11,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.destructiveRed.withValues(
                                alpha: 0.09,
                              ),
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(
                                color: AppColors.destructiveRed.withValues(
                                  alpha: 0.30,
                                ),
                              ),
                            ),
                            child: Row(
                              children: <Widget>[
                                const Icon(
                                  Icons.error_outline_rounded,
                                  color: AppColors.destructiveRed,
                                  size: 18,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    _generationError!,
                                    style: const TextStyle(
                                      color: AppColors.destructiveRed,
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                        const SizedBox(height: 10),
                        FilledButton(
                          key: const ValueKey('ai_generate_flashcards_button'),
                          onPressed: (_selectedNote != null && !_isGenerating)
                              ? _generateFlashcards
                              : null,
                          style: FilledButton.styleFrom(
                            backgroundColor: AppColors.primaryPurple,
                            foregroundColor: Colors.white,
                            disabledBackgroundColor: AppColors.primaryPurple
                                .withValues(alpha: 0.38),
                            disabledForegroundColor: Colors.white.withValues(
                              alpha: 0.82,
                            ),
                            minimumSize: const Size(double.infinity, 52),
                            shape: const StadiumBorder(),
                          ),
                          child: _isGenerating
                              ? const Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  mainAxisSize: MainAxisSize.min,
                                  children: <Widget>[
                                    SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2.2,
                                        color: Colors.white,
                                      ),
                                    ),
                                    SizedBox(width: 10),
                                    Flexible(
                                      child: Text(
                                        'Owli is reading your note...',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                  ],
                                )
                              : const Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  mainAxisSize: MainAxisSize.min,
                                  children: <Widget>[
                                    Icon(Icons.auto_awesome_rounded, size: 19),
                                    SizedBox(width: 8),
                                    Flexible(
                                      child: Text(
                                        'Generate Flashcards',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 15,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                        ),
                        const SizedBox(height: 10),
                        OutlinedButton.icon(
                          key: const ValueKey('ai_study_tools_button'),
                          onPressed: _selectedNote == null || _isGenerating
                              ? null
                              : () => Navigator.of(
                                  context,
                                ).pop(AiStudyRequestedResult(_selectedNote!)),
                          icon: const Icon(Icons.psychology_alt_outlined),
                          label: const Text('Summary, Quiz & Reviewer'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppColors.primaryPurple,
                            minimumSize: const Size(double.infinity, 50),
                            shape: const StadiumBorder(),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            SizedBox(
              width: _badgeSize,
              height: _badgeSize,
              child: Stack(
                alignment: Alignment.center,
                clipBehavior: Clip.none,
                children: <Widget>[
                  Positioned(
                    width: _auraCanvasSize,
                    height: _auraCanvasSize,
                    child: IgnorePointer(
                      child: RepaintBoundary(
                        child: CustomPaint(
                          key: const ValueKey('quick_actions_cosmic_aura'),
                          painter: _QuickActionsCosmicAuraPainter(
                            repaint: auraRepaint,
                            ambient: _ambientController,
                            flare: _flareAnimation,
                          ),
                        ),
                      ),
                    ),
                  ),
                  AnimatedBuilder(
                    animation: mascotMotion,
                    builder: (BuildContext context, Widget? child) {
                      final double ambientFloatY = _ambientController != null
                          ? math.sin(_ambientController!.value * math.pi * 2) *
                                3.2
                          : 0.0;
                      return Opacity(
                        opacity: _entranceOpacity.value.clamp(0.0, 1.0),
                        child: Transform.translate(
                          offset: Offset(
                            0,
                            _bounceOffsetY.value + ambientFloatY,
                          ),
                          child: Transform.scale(
                            scale: _entranceScale.value,
                            child: Transform.rotate(
                              angle: _wiggleAngleRad.value,
                              child: child,
                            ),
                          ),
                        ),
                      );
                    },
                    child: AnimatedRotation(
                      key: const ValueKey('quick_actions_mascot_rotation'),
                      turns: _reactionTurns,
                      duration: const Duration(milliseconds: 160),
                      curve: Curves.easeOutCubic,
                      child: AnimatedScale(
                        key: const ValueKey('quick_actions_mascot_scale'),
                        scale: _reactionScale,
                        duration: const Duration(milliseconds: 160),
                        curve: Curves.easeOutCubic,
                        child: const OwliMascotBadge.modal(),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SavedNotePickerMenuDialog extends StatelessWidget {
  const _SavedNotePickerMenuDialog({
    required this.notes,
    required this.selectedNoteId,
    required this.triggerRect,
  });

  final List<NoteItem> notes;
  final String? selectedNoteId;
  final Rect? triggerRect;

  @override
  Widget build(BuildContext context) {
    final MediaQueryData mq = MediaQuery.of(context);
    final Size screenSize = mq.size;
    final EdgeInsets safePadding = mq.padding;

    final double menuWidth = triggerRect != null
        ? math
              .max(triggerRect!.width, 240.0)
              .clamp(240.0, screenSize.width - 36)
        : (screenSize.width - 44).clamp(240.0, 360.0);

    final double maxMenuHeight = math.min(
      300.0,
      screenSize.height - safePadding.top - safePadding.bottom - 48,
    );

    final Widget menuCard = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24.0),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: AppColors.cosmicGradientBottom.withValues(alpha: 0.28),
            blurRadius: 28,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: Material(
        key: const ValueKey('ai_note_picker_menu'),
        color: AppColors.cardSurface,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24.0),
          side: const BorderSide(color: AppColors.lavenderBorder, width: 1.4),
        ),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          width: menuWidth,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxMenuHeight),
            child: ListView.separated(
              shrinkWrap: true,
              padding: const EdgeInsets.all(10),
              itemCount: notes.length,
              separatorBuilder: (_, _) => const SizedBox(height: 4),
              itemBuilder: (BuildContext context, int index) {
                final NoteItem note = notes[index];
                final bool isSelected = note.id == selectedNoteId;

                return Material(
                  color: isSelected
                      ? AppColors.softLavender
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(16),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    key: ValueKey<String>('ai_note_option_${note.id}'),
                    onTap: () => Navigator.of(context).pop(note),
                    borderRadius: BorderRadius.circular(16),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 11,
                      ),
                      child: Row(
                        children: <Widget>[
                          CosmicIconBadge(
                            icon: Icons.description_outlined,
                            tone: isSelected
                                ? CosmicBadgeTone.violet
                                : CosmicBadgeTone.aqua,
                            size: 34,
                            iconSize: 17,
                            borderRadius: BorderRadius.circular(11),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Text(
                                  note.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: AppColors.deepPlum,
                                    fontSize: 14.5,
                                    fontWeight: isSelected
                                        ? FontWeight.w800
                                        : FontWeight.w700,
                                  ),
                                ),
                                if (note.body.trim().isNotEmpty) ...<Widget>[
                                  const SizedBox(height: 2),
                                  Text(
                                    note.body,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: AppColors.mutedPlum,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          if (isSelected) ...<Widget>[
                            const SizedBox(width: 8),
                            const Icon(
                              Icons.check_rounded,
                              color: AppColors.primaryPurple,
                              size: 20,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );

    if (triggerRect == null) {
      return SafeArea(child: Center(child: menuCard));
    }

    final double left = triggerRect!.left.clamp(
      18.0,
      math.max(18.0, screenSize.width - menuWidth - 18.0),
    );
    final double estimatedHeight = math.min(
      maxMenuHeight,
      (notes.length * 64.0) + 20.0,
    );
    final double aboveTop = triggerRect!.top - estimatedHeight - 8.0;
    final double belowTop = triggerRect!.bottom + 8.0;
    final double preferredTop = aboveTop >= safePadding.top + 16.0
        ? aboveTop
        : belowTop;
    final double maxTop = math.max(
      safePadding.top + 16.0,
      screenSize.height - safePadding.bottom - estimatedHeight - 16.0,
    );
    final double top = preferredTop.clamp(safePadding.top + 16.0, maxTop);

    return Stack(
      children: <Widget>[Positioned(left: left, top: top, child: menuCard)],
    );
  }
}

class _QuickActionsCosmicAuraPainter extends CustomPainter {
  const _QuickActionsCosmicAuraPainter({
    required Listenable repaint,
    required this.ambient,
    required this.flare,
  }) : super(repaint: repaint);

  final Animation<double>? ambient;
  final Animation<double> flare;

  @override
  void paint(Canvas canvas, Size size) {
    final Offset center = size.center(Offset.zero);
    final double phase = ambient?.value ?? 0.0;
    final double fullTurn = phase * math.pi * 2;
    final double pulse = 0.5 + (0.5 * math.sin(fullTurn));
    final double flareValue = flare.value.clamp(0.0, 1.0);

    // 1. Glowing radial purple/gold aura halo behind Owli.
    final double haloRadius =
        (size.shortestSide * 0.44) *
        (0.94 + (0.08 * pulse) + (0.12 * flareValue));
    final double haloBoost = 1.0 + (0.48 * flareValue);

    final Paint haloPaint = Paint()
      ..shader = RadialGradient(
        colors: <Color>[
          AppColors.goldAccent.withValues(
            alpha: ((0.22 + 0.10 * pulse) * haloBoost).clamp(0.0, 0.72),
          ),
          AppColors.primaryPurpleLight.withValues(
            alpha: ((0.38 + 0.14 * pulse) * haloBoost).clamp(0.0, 0.85),
          ),
          AppColors.orchidPink.withValues(
            alpha: ((0.18 + 0.08 * pulse) * haloBoost).clamp(0.0, 0.55),
          ),
          AppColors.primaryPurple.withValues(alpha: 0.0),
        ],
        stops: const <double>[0.0, 0.46, 0.74, 1.0],
      ).createShader(Rect.fromCircle(center: center, radius: haloRadius));
    canvas.drawCircle(center, haloRadius, haloPaint);

    // 2. Two counter-rotating dotted orbital rings.
    final double innerRingR = size.shortestSide * 0.35;
    final double outerRingR = size.shortestSide * 0.43;

    _drawDottedOrbitRing(
      canvas: canvas,
      center: center,
      radius: innerRingR,
      dotCount: 16,
      rotationRad: fullTurn,
      dotRadius: 1.4 + (0.4 * flareValue),
      color: AppColors.goldAccent.withValues(
        alpha: (0.46 + (0.28 * flareValue)).clamp(0.0, 0.92),
      ),
    );
    _drawDottedOrbitRing(
      canvas: canvas,
      center: center,
      radius: outerRingR,
      dotCount: 22,
      rotationRad: -fullTurn * 0.75,
      dotRadius: 1.3 + (0.35 * flareValue),
      color: AppColors.moonLavender.withValues(
        alpha: (0.38 + (0.26 * flareValue)).clamp(0.0, 0.85),
      ),
    );

    // 3. Four orbiting gold/aqua/orchid/lavender 4-point sparkles.
    const List<Color> sparkleColors = <Color>[
      AppColors.goldAccent,
      AppColors.cosmicAqua,
      AppColors.orchidPink,
      AppColors.moonLavender,
    ];
    const List<double> baseAngles = <double>[-0.78, 0.68, 2.35, -2.35];

    for (int i = 0; i < sparkleColors.length; i++) {
      final double orbitRadius = i.isEven ? outerRingR : innerRingR;
      final double direction = i.isEven ? 1.0 : -1.0;
      final double angle = baseAngles[i] + (direction * fullTurn);
      final double bob = math.sin(fullTurn + (i * 1.57)) * 3.0;
      final double twinkle =
          0.62 + (0.38 * (0.5 + 0.5 * math.sin((fullTurn * 2) + (i * 1.2))));

      final Offset pos = Offset(
        center.dx + (orbitRadius * math.cos(angle)),
        center.dy + (orbitRadius * math.sin(angle)) + bob,
      );
      final double arm =
          (5.0 + (i.isEven ? 1.2 : 0.4)) *
          twinkle *
          (1.0 + (0.24 * flareValue));
      final Color color = sparkleColors[i];

      canvas.drawCircle(
        pos,
        arm * 1.15,
        Paint()
          ..color = color.withValues(
            alpha: (0.22 + (0.20 * flareValue)).clamp(0.0, 0.55),
          ),
      );

      _drawFourPointSparkle(
        canvas,
        pos,
        arm,
        Paint()
          ..color = color.withValues(
            alpha: (0.82 * twinkle + (0.18 * flareValue)).clamp(0.0, 1.0),
          ),
      );
    }
  }

  void _drawDottedOrbitRing({
    required Canvas canvas,
    required Offset center,
    required double radius,
    required int dotCount,
    required double rotationRad,
    required double dotRadius,
    required Color color,
  }) {
    final Paint paint = Paint()..color = color;
    final double step = (math.pi * 2) / dotCount;
    for (int i = 0; i < dotCount; i++) {
      final double angle = rotationRad + (i * step);
      final Offset pos = Offset(
        center.dx + (radius * math.cos(angle)),
        center.dy + (radius * math.sin(angle)),
      );
      canvas.drawCircle(pos, dotRadius, paint);
    }
  }

  void _drawFourPointSparkle(
    Canvas canvas,
    Offset center,
    double arm,
    Paint paint,
  ) {
    final Path path = Path()
      ..moveTo(center.dx, center.dy - arm)
      ..quadraticBezierTo(center.dx, center.dy, center.dx + arm, center.dy)
      ..quadraticBezierTo(center.dx, center.dy, center.dx, center.dy + arm)
      ..quadraticBezierTo(center.dx, center.dy, center.dx - arm, center.dy)
      ..quadraticBezierTo(center.dx, center.dy, center.dx, center.dy - arm)
      ..close();
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _QuickActionsCosmicAuraPainter oldDelegate) {
    return oldDelegate.ambient != ambient || oldDelegate.flare != flare;
  }
}

class _ShortcutCard extends StatefulWidget {
  const _ShortcutCard({
    super.key,
    required this.label,
    required this.backgroundColor,
    required this.badgeTone,
    required this.textColor,
    required this.icon,
    required this.onTap,
    this.onHighlightChanged,
  });

  final String label;
  final Color backgroundColor;
  final CosmicBadgeTone badgeTone;
  final Color textColor;
  final IconData icon;
  final VoidCallback onTap;
  final ValueChanged<bool>? onHighlightChanged;

  @override
  State<_ShortcutCard> createState() => _ShortcutCardState();
}

class _ShortcutCardState extends State<_ShortcutCard> {
  bool _isPressed = false;

  void _setPressed(bool pressed) {
    if (_isPressed != pressed) {
      setState(() => _isPressed = pressed);
    }
    widget.onHighlightChanged?.call(pressed);
  }

  @override
  Widget build(BuildContext context) {
    final BorderRadius radius = BorderRadius.circular(AppSpacing.radiusInput);

    return AnimatedScale(
      scale: _isPressed ? 0.97 : 1.0,
      duration: const Duration(milliseconds: 100),
      curve: Curves.easeOutCubic,
      child: Material(
        color: widget.backgroundColor,
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: widget.onTap,
          onHighlightChanged: _setPressed,
          borderRadius: radius,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                CosmicIconBadge(
                  icon: widget.icon,
                  tone: widget.badgeTone,
                  size: 44,
                  iconSize: 21,
                  borderRadius: BorderRadius.circular(14),
                ),
                const SizedBox(height: 10),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    widget.label,
                    maxLines: 1,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: widget.textColor,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _FocusTimerShortcutTile extends StatefulWidget {
  const _FocusTimerShortcutTile({
    super.key,
    required this.onTap,
    this.onHighlightChanged,
  });

  final VoidCallback onTap;
  final ValueChanged<bool>? onHighlightChanged;

  @override
  State<_FocusTimerShortcutTile> createState() =>
      _FocusTimerShortcutTileState();
}

class _FocusTimerShortcutTileState extends State<_FocusTimerShortcutTile> {
  bool _isPressed = false;

  void _setPressed(bool pressed) {
    if (_isPressed != pressed) {
      setState(() => _isPressed = pressed);
    }
    widget.onHighlightChanged?.call(pressed);
  }

  @override
  Widget build(BuildContext context) {
    final BorderRadius radius = BorderRadius.circular(AppSpacing.radiusInput);

    return AnimatedScale(
      scale: _isPressed ? 0.98 : 1.0,
      duration: const Duration(milliseconds: 100),
      curve: Curves.easeOutCubic,
      child: Material(
        color: AppColors.softLavender,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: const BorderSide(color: AppColors.lavenderBorder, width: 1.2),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: widget.onTap,
          onHighlightChanged: _setPressed,
          borderRadius: radius,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            child: Row(
              children: <Widget>[
                CosmicIconBadge(
                  icon: Icons.timer_rounded,
                  tone: CosmicBadgeTone.amber,
                  size: 38,
                  iconSize: 19,
                  borderRadius: BorderRadius.circular(12),
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        'Focus Timer',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: AppColors.deepPlum,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(
                        'Pomodoro sessions & study streaks',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: AppColors.mutedPlum,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
                const Icon(
                  Icons.chevron_right_rounded,
                  color: AppColors.primaryPurple,
                  size: 20,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
