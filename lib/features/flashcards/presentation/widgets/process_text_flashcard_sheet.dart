import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../../core/services/owli_sound_service.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/theme/app_typography.dart';
import '../../../../core/widgets/cosmic_card.dart';
import '../../../../core/widgets/cosmic_icon_badge.dart';
import '../../../../core/widgets/floating_tag_pill.dart';
import '../../../../core/widgets/owli_mascot_badge.dart';
import '../../../notes/domain/models/note_item.dart';
import '../../data/services/mock_flashcard_generator_service.dart';
import '../../domain/models/deck.dart';
import '../../domain/repositories/study_repository.dart';
import '../../domain/services/flashcard_generator_service.dart';

/// Builds a concise deck or note title from a highlighted excerpt.
String deriveProcessTextTitle(String text) {
  final String collapsed = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (collapsed.isEmpty) return 'Captured Note';

  final String firstClause = collapsed.split(RegExp(r'[.!?\n;:]')).first.trim();
  final String candidate = firstClause.length >= 4 ? firstClause : collapsed;
  final List<String> words = candidate
      .split(' ')
      .where((w) => w.isNotEmpty)
      .toList();
  String shortened = words.take(6).join(' ');
  if (shortened.length > 42) {
    shortened = '${shortened.substring(0, 39).trimRight()}...';
  }
  return shortened.isEmpty ? 'Captured Note' : shortened;
}

/// Result returned when [ProcessTextFlashcardSheet] completes an action.
sealed class ProcessTextCaptureResult {
  const ProcessTextCaptureResult();
}

/// Returned when the user saves the captured highlight as a single flashcard.
class ProcessTextSavedSingleCardResult extends ProcessTextCaptureResult {
  const ProcessTextSavedSingleCardResult({
    required this.deckTitle,
    required this.createdNewDeck,
  });

  final String deckTitle;
  final bool createdNewDeck;
}

/// Returned when Owli AI finishes generating flashcards from the highlight.
class ProcessTextGenerateAiCardsResult extends ProcessTextCaptureResult {
  const ProcessTextGenerateAiCardsResult({
    required this.sourceNote,
    required this.drafts,
  });

  final NoteItem sourceNote;
  final List<GeneratedFlashcardDraft> drafts;
}

/// Returned when the user chooses to study the highlight with Owli AI.
class ProcessTextStudyWithAiResult extends ProcessTextCaptureResult {
  const ProcessTextStudyWithAiResult({required this.sourceNote});

  final NoteItem sourceNote;
}

/// Presents [ProcessTextFlashcardSheet] over a dimmed cosmic scrim.
Future<ProcessTextCaptureResult?> showProcessTextFlashcardSheet(
  BuildContext context, {
  required String capturedText,
  required StudyRepository repository,
  required String subjectId,
  FlashcardGeneratorService? generatorService,
}) {
  return showModalBottomSheet<ProcessTextCaptureResult>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: const Color(0xFF140933).withValues(alpha: 0.72),
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => ProcessTextFlashcardSheet(
      capturedText: capturedText,
      repository: repository,
      subjectId: subjectId,
      generatorService: generatorService,
    ),
  );
}

/// Cosmic quick-capture sheet opened when Android shares highlighted text via
/// `ACTION_PROCESS_TEXT` ("Add to Owli").
class ProcessTextFlashcardSheet extends StatefulWidget {
  const ProcessTextFlashcardSheet({
    super.key,
    required this.capturedText,
    required this.repository,
    required this.subjectId,
    this.generatorService,
  });

  final String capturedText;
  final StudyRepository repository;
  final String subjectId;
  final FlashcardGeneratorService? generatorService;

  @override
  State<ProcessTextFlashcardSheet> createState() =>
      _ProcessTextFlashcardSheetState();
}

class _ProcessTextFlashcardSheetState extends State<ProcessTextFlashcardSheet> {
  static const double _badgeSize = 74;
  static const double _badgeOverlap = _badgeSize / 2;
  static const String _createNewDeckSentinel = '__create_new_deck__';

  late final TextEditingController _frontController;
  late final TextEditingController _backController;
  late final TextEditingController _newDeckTitleController;

  List<Deck> _activeDecks = const <Deck>[];
  String _selectedDeckId = _createNewDeckSentinel;
  bool _isLoadingDecks = true;
  bool _isSavingCard = false;
  bool _isGeneratingAi = false;
  String? _errorMessage;

  FlashcardGeneratorService get _generatorService =>
      widget.generatorService ?? const MockFlashcardGeneratorService();

  bool get _isBusy => _isSavingCard || _isGeneratingAi;

  @override
  void initState() {
    super.initState();
    _frontController = TextEditingController();
    _backController = TextEditingController(text: widget.capturedText.trim());
    _newDeckTitleController = TextEditingController(
      text: deriveProcessTextTitle(widget.capturedText),
    );
    _loadDecks();
  }

  @override
  void dispose() {
    _frontController.dispose();
    _backController.dispose();
    _newDeckTitleController.dispose();
    super.dispose();
  }

  Future<void> _loadDecks() async {
    try {
      final List<Deck> decks = await widget.repository.fetchDecks();
      final List<Deck> active = decks
          .where((Deck deck) => !deck.isInTrash && !deck.isArchived)
          .toList(growable: false);
      if (!mounted) return;
      setState(() {
        _activeDecks = active;
        _selectedDeckId = active.isNotEmpty
            ? active.first.id
            : _createNewDeckSentinel;
        _isLoadingDecks = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _activeDecks = const <Deck>[];
        _selectedDeckId = _createNewDeckSentinel;
        _isLoadingDecks = false;
      });
    }
  }

  void _swapFrontAndBack() {
    final String front = _frontController.text;
    final String back = _backController.text;
    setState(() {
      _frontController.text = back;
      _backController.text = front;
      _errorMessage = null;
    });
  }

  NoteItem _buildTempNote() {
    final String excerpt = widget.capturedText.trim();
    return NoteItem(
      id: 'process-text-${DateTime.now().microsecondsSinceEpoch}',
      subjectId: widget.subjectId,
      title: deriveProcessTextTitle(excerpt),
      body: excerpt,
      updatedAt: DateTime.now(),
    );
  }

  Future<void> _saveSingleCard() async {
    if (_isBusy) return;

    final String front = _frontController.text.trim();
    final String back = _backController.text.trim();
    if (front.isEmpty || back.isEmpty) {
      setState(() {
        _errorMessage = 'Please fill in both the Front and Back of the card.';
      });
      return;
    }

    final bool creatingNewDeck = _selectedDeckId == _createNewDeckSentinel;
    final String newDeckTitle = _newDeckTitleController.text.trim();
    if (creatingNewDeck && newDeckTitle.isEmpty) {
      setState(() {
        _errorMessage = 'Enter a title for your new deck.';
      });
      return;
    }

    setState(() {
      _isSavingCard = true;
      _errorMessage = null;
    });

    try {
      String targetDeckId = _selectedDeckId;
      String targetDeckTitle = '';

      if (creatingNewDeck) {
        await widget.repository.createDeck(
          subjectId: widget.subjectId,
          title: newDeckTitle,
          description: 'Captured from highlighted text',
        );
        final List<Deck> refreshed = await widget.repository.fetchDecks();
        final List<Deck> activeRefreshed = refreshed
            .where((Deck d) => !d.isInTrash)
            .toList(growable: false);
        final Deck createdDeck = activeRefreshed.firstWhere(
          (Deck d) => d.title == newDeckTitle,
          orElse: () => activeRefreshed.first,
        );
        targetDeckId = createdDeck.id;
        targetDeckTitle = createdDeck.title;
      } else {
        final Deck selected = _activeDecks.firstWhere(
          (Deck d) => d.id == _selectedDeckId,
        );
        targetDeckTitle = selected.title;
      }

      await widget.repository.createFlashcard(
        deckId: targetDeckId,
        front: front,
        back: back,
      );

      unawaited(OwliSoundService.instance.playPop());

      if (!mounted) return;
      Navigator.of(context).pop<ProcessTextCaptureResult>(
        ProcessTextSavedSingleCardResult(
          deckTitle: targetDeckTitle,
          createdNewDeck: creatingNewDeck,
        ),
      );
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _isSavingCard = false;
        _errorMessage = 'Could not save flashcard. Please try again.';
      });
    }
  }

  Future<void> _generateAiFlashcards() async {
    if (_isBusy) return;
    setState(() {
      _isGeneratingAi = true;
      _errorMessage = null;
    });

    final NoteItem tempNote = _buildTempNote();
    try {
      final List<GeneratedFlashcardDraft> drafts = await _generatorService
          .generateFromNote(noteTitle: tempNote.title, noteBody: tempNote.body);
      if (!mounted) return;
      if (drafts.isEmpty) {
        setState(() {
          _isGeneratingAi = false;
          _errorMessage = 'Could not generate flashcards from this snippet.';
        });
        return;
      }
      Navigator.of(context).pop<ProcessTextCaptureResult>(
        ProcessTextGenerateAiCardsResult(sourceNote: tempNote, drafts: drafts),
      );
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _isGeneratingAi = false;
        _errorMessage = error is FlashcardGenerationException
            ? error.message
            : 'Could not generate AI flashcards right now.';
      });
    }
  }

  void _studyWithOwliAi() {
    if (_isBusy) return;
    Navigator.of(context).pop<ProcessTextCaptureResult>(
      ProcessTextStudyWithAiResult(sourceNote: _buildTempNote()),
    );
  }

  InputDecoration _fieldDecoration({
    required String label,
    required String hint,
  }) {
    return InputDecoration(
      labelText: label,
      hintText: hint,
      isDense: true,
      filled: true,
      fillColor: AppColors.softLavender,
      labelStyle: const TextStyle(
        color: AppColors.cosmicViolet,
        fontSize: 13,
        fontWeight: FontWeight.w700,
      ),
      hintStyle: TextStyle(
        color: AppColors.mutedPlum.withValues(alpha: 0.72),
        fontSize: 13.5,
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppSpacing.radiusInput),
        borderSide: const BorderSide(color: AppColors.lavenderBorder),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppSpacing.radiusInput),
        borderSide: const BorderSide(color: AppColors.lavenderBorder),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppSpacing.radiusInput),
        borderSide: const BorderSide(
          color: AppColors.primaryPurple,
          width: 1.6,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final double bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final double maxHeight = MediaQuery.sizeOf(context).height * 0.88;
    final String trimmedExcerpt = widget.capturedText.trim();

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.topCenter,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.only(top: _badgeOverlap),
              child: Container(
                width: double.infinity,
                decoration: BoxDecoration(
                  color: AppColors.cardSurface,
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(AppSpacing.radiusCard),
                  ),
                  boxShadow: <BoxShadow>[
                    BoxShadow(
                      color: AppColors.cosmicGradientBottom.withValues(
                        alpha: 0.34,
                      ),
                      blurRadius: 28,
                      offset: const Offset(0, -6),
                    ),
                  ],
                ),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 48, 20, 22),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          const FloatingTagPill(
                            label: 'Highlight Capture',
                            dotColor: AppColors.goldAccent,
                            backgroundColor: AppColors.softLavender,
                            textColor: AppColors.primaryPurple,
                            tiltDegrees: -1.5,
                          ),
                          const Spacer(),
                          IconButton(
                            key: const ValueKey('process_text_close_button'),
                            onPressed: _isBusy
                                ? null
                                : () => Navigator.of(context).pop(),
                            icon: const Icon(
                              Icons.close_rounded,
                              color: AppColors.mutedPlum,
                            ),
                            tooltip: 'Close',
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Add highlight to Owli',
                        style: AppTypography.sectionTitle(
                          color: AppColors.deepPlum,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Save this excerpt as a flashcard or launch Owli AI instantly.',
                        style: AppTypography.bodyMuted(),
                      ),
                      const SizedBox(height: 14),
                      CosmicCard(
                        key: const ValueKey('process_text_excerpt_preview'),
                        showBackPlate: false,
                        color: AppColors.softLavender,
                        borderRadius: 18,
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Row(
                              children: <Widget>[
                                const Icon(
                                  Icons.format_quote_rounded,
                                  size: 16,
                                  color: AppColors.primaryPurple,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  'CAPTURED EXCERPT',
                                  style: AppTypography.label(
                                    color: AppColors.primaryPurple,
                                  ).copyWith(fontSize: 11, letterSpacing: 0.6),
                                ),
                                const Spacer(),
                                Text(
                                  '${trimmedExcerpt.length} chars',
                                  style: AppTypography.caption(),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Text(
                              trimmedExcerpt,
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: AppTypography.body(
                                color: AppColors.deepPlum,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (_errorMessage != null) ...<Widget>[
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.destructiveRed.withValues(
                              alpha: 0.08,
                            ),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: AppColors.destructiveRed.withValues(
                                alpha: 0.3,
                              ),
                            ),
                          ),
                          child: Row(
                            children: <Widget>[
                              const Icon(
                                Icons.error_outline_rounded,
                                size: 18,
                                color: AppColors.destructiveRed,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  _errorMessage!,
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
                      const SizedBox(height: 14),
                      // Action 1: Save as Single Card
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: AppColors.cardSurface,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: AppColors.lavenderBorder,
                            width: 1.4,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            Row(
                              children: <Widget>[
                                const CosmicIconBadge(
                                  icon: Icons.style_rounded,
                                  tone: CosmicBadgeTone.violet,
                                  size: 42,
                                  iconSize: 20,
                                  borderRadius: BorderRadius.all(
                                    Radius.circular(14),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: <Widget>[
                                      Text(
                                        'Save as Single Card',
                                        style: AppTypography.cardTitle(),
                                      ),
                                      Text(
                                        'Pre-filled as Back · swap in 1 tap',
                                        style: AppTypography.caption(),
                                      ),
                                    ],
                                  ),
                                ),
                                OutlinedButton.icon(
                                  key: const ValueKey(
                                    'process_text_swap_button',
                                  ),
                                  onPressed: _isBusy ? null : _swapFrontAndBack,
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: AppColors.primaryPurple,
                                    side: const BorderSide(
                                      color: AppColors.lavenderBorder,
                                    ),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 6,
                                    ),
                                    minimumSize: const Size(0, 34),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(
                                        AppSpacing.radiusPill,
                                      ),
                                    ),
                                  ),
                                  icon: const Icon(
                                    Icons.swap_vert_rounded,
                                    size: 16,
                                  ),
                                  label: const Text(
                                    'Swap',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            TextField(
                              key: const ValueKey('process_text_front_field'),
                              controller: _frontController,
                              enabled: !_isBusy,
                              textCapitalization: TextCapitalization.sentences,
                              style: const TextStyle(
                                color: AppColors.deepPlum,
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                              ),
                              decoration: _fieldDecoration(
                                label: 'Front (Question / Term)',
                                hint: 'What question does this answer?',
                              ),
                            ),
                            const SizedBox(height: 10),
                            TextField(
                              key: const ValueKey('process_text_back_field'),
                              controller: _backController,
                              enabled: !_isBusy,
                              minLines: 2,
                              maxLines: 4,
                              textCapitalization: TextCapitalization.sentences,
                              style: const TextStyle(
                                color: AppColors.deepPlum,
                                fontSize: 14,
                                fontWeight: FontWeight.w500,
                              ),
                              decoration: _fieldDecoration(
                                label: 'Back (Answer)',
                                hint: 'Captured answer text',
                              ),
                            ),
                            const SizedBox(height: 10),
                            if (_isLoadingDecks)
                              const Padding(
                                padding: EdgeInsets.symmetric(vertical: 8),
                                child: LinearProgressIndicator(
                                  color: AppColors.primaryPurple,
                                  backgroundColor: AppColors.softLavender,
                                ),
                              )
                            else
                              DropdownButtonFormField<String>(
                                key: const ValueKey(
                                  'process_text_deck_dropdown',
                                ),
                                initialValue: _selectedDeckId,
                                isExpanded: true,
                                decoration: _fieldDecoration(
                                  label: 'Destination Deck',
                                  hint: 'Choose a deck',
                                ),
                                items: <DropdownMenuItem<String>>[
                                  for (final Deck deck in _activeDecks)
                                    DropdownMenuItem<String>(
                                      value: deck.id,
                                      child: Text(
                                        deck.title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: AppColors.deepPlum,
                                          fontSize: 14,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  const DropdownMenuItem<String>(
                                    value: _createNewDeckSentinel,
                                    child: Text(
                                      '+ Create new deck',
                                      style: TextStyle(
                                        color: AppColors.primaryPurple,
                                        fontSize: 14,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                ],
                                onChanged: _isBusy
                                    ? null
                                    : (String? value) {
                                        if (value == null) return;
                                        setState(() {
                                          _selectedDeckId = value;
                                          _errorMessage = null;
                                        });
                                      },
                              ),
                            if (!_isLoadingDecks &&
                                _selectedDeckId ==
                                    _createNewDeckSentinel) ...<Widget>[
                              const SizedBox(height: 10),
                              TextField(
                                key: const ValueKey(
                                  'process_text_new_deck_field',
                                ),
                                controller: _newDeckTitleController,
                                enabled: !_isBusy,
                                textCapitalization: TextCapitalization.words,
                                style: const TextStyle(
                                  color: AppColors.deepPlum,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                                decoration: _fieldDecoration(
                                  label: 'New Deck Title',
                                  hint: 'e.g. Biology Key Terms',
                                ),
                              ),
                            ],
                            const SizedBox(height: 12),
                            FilledButton.icon(
                              key: const ValueKey(
                                'process_text_save_card_button',
                              ),
                              onPressed: _isBusy ? null : _saveSingleCard,
                              style: FilledButton.styleFrom(
                                backgroundColor: AppColors.primaryPurple,
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(
                                  vertical: 13,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(
                                    AppSpacing.radiusPill,
                                  ),
                                ),
                              ),
                              icon: _isSavingCard
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.white,
                                      ),
                                    )
                                  : const Icon(
                                      Icons.bookmark_add_rounded,
                                      size: 18,
                                    ),
                              label: Text(
                                _isSavingCard ? 'Saving...' : 'Save Flashcard',
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      // Action 2: Generate AI Flashcards
                      _CaptureActionTile(
                        key: const ValueKey('process_text_generate_ai_button'),
                        icon: Icons.auto_awesome_rounded,
                        tone: CosmicBadgeTone.amber,
                        title: 'Generate AI Flashcards',
                        subtitle:
                            'Turn this excerpt into ready-to-review Q&A cards',
                        isLoading: _isGeneratingAi,
                        onTap: _isBusy ? null : _generateAiFlashcards,
                      ),
                      const SizedBox(height: 10),
                      // Action 3: Study with Owli AI
                      _CaptureActionTile(
                        key: const ValueKey('process_text_study_ai_button'),
                        icon: Icons.psychology_rounded,
                        tone: CosmicBadgeTone.aqua,
                        title: 'Study with Owli AI',
                        subtitle: 'Summarize, quiz, or build a reviewer from this text',
                        onTap: _isBusy ? null : _studyWithOwliAi,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Positioned(top: 0, child: OwliMascotBadge.modal()),
          ],
        ),
      ),
    );
  }
}

class _CaptureActionTile extends StatelessWidget {
  const _CaptureActionTile({
    super.key,
    required this.icon,
    required this.tone,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.isLoading = false,
  });

  final IconData icon;
  final CosmicBadgeTone tone;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;
  final bool isLoading;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.softLavender,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: AppColors.lavenderBorder, width: 1.2),
          ),
          child: Row(
            children: <Widget>[
              CosmicIconBadge(
                icon: icon,
                tone: tone,
                size: 46,
                iconSize: 22,
                borderRadius: const BorderRadius.all(Radius.circular(14)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(title, style: AppTypography.cardTitle()),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.caption(),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (isLoading)
                const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.2,
                    color: AppColors.primaryPurple,
                  ),
                )
              else
                const Icon(
                  Icons.chevron_right_rounded,
                  color: AppColors.primaryPurple,
                ),
            ],
          ),
        ),
      ),
    );
  }
}
