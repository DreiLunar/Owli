import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/widgets/cosmic_widgets.dart';
import '../../data/mock/mock_study_store.dart';
import '../../data/repositories/mock_study_repository.dart';
import '../../domain/models/deck.dart';
import '../../domain/models/flashcard.dart';
import '../../domain/models/study_progress.dart';
import '../../domain/repositories/study_repository.dart';
import '../../domain/services/spaced_repetition_scheduler.dart';
import '../../domain/services/study_session_controller.dart';
import 'create_deck_screen.dart';
import 'create_flashcard_screen.dart';
import 'study_session_screen.dart';
import 'study_tools_screen.dart';

/// Cosmic Purple Deck Details / Flashcards screen.
class DeckDetailsScreen extends StatefulWidget {
  final Deck deck;
  final MockStudyStore? store;
  final StudyRepository? repository;
  final VoidCallback? onProgressChanged;

  const DeckDetailsScreen({
    super.key,
    required this.deck,
    required MockStudyStore this.store,
    this.onProgressChanged,
  }) : repository = null;

  const DeckDetailsScreen.withRepository({
    super.key,
    required this.deck,
    required StudyRepository this.repository,
    this.onProgressChanged,
  }) : store = null;

  @override
  State<DeckDetailsScreen> createState() => _DeckDetailsScreenState();
}

enum _CardStatusFilter { all, newCards, learning, due, mastered }

class _DeckDetailsScreenState extends State<DeckDetailsScreen> {
  late final StudyRepository _repository;
  late Deck deck;

  List<Flashcard> flashcards = const <Flashcard>[];
  List<StudyProgress> _progress = const <StudyProgress>[];
  String _cardSearch = '';
  _CardStatusFilter _cardStatusFilter = _CardStatusFilter.all;

  bool _loading = false;
  bool _busy = false;
  bool _loadFailed = false;

  bool get _disabled => _loading || _busy || _loadFailed;

  bool get _mutationsDisabled =>
      _disabled || deck.isDeleting || deck.isArchived || deck.isInTrash;

  // Matches the current Firebase transaction limit.
  static const int _sessionLimit = 10;

  @override
  void initState() {
    super.initState();

    deck = widget.deck;
    _repository =
        widget.repository ?? MockStudyRepository(store: widget.store!);

    _reload();
  }

  Future<void> _reload() async {
    if (!mounted || _loading) return;

    setState(() {
      _loading = true;
      _loadFailed = false;
    });

    try {
      final List<Deck> decks = await _repository.fetchDecks();
      final Deck latestDeck = decks.singleWhere(
        (Deck item) => item.id == deck.id,
      );
      final List<Flashcard> cards = await _repository.fetchFlashcards(
        deckId: deck.id,
      );
      final List<StudyProgress> progress = await _repository.fetchProgress(
        deckId: deck.id,
      );

      if (!mounted) return;

      final Set<String> cardIds = cards
          .map((Flashcard card) => card.id)
          .toSet();

      setState(() {
        deck = latestDeck;
        flashcards = List<Flashcard>.unmodifiable(cards);
        _progress = List<StudyProgress>.unmodifiable(
          progress.where((StudyProgress item) => cardIds.contains(item.cardId)),
        );
      });
    } catch (error) {
      debugPrint('Deck loading failed: ${error.runtimeType}');

      if (!mounted) return;

      setState(() {
        _loadFailed = true;
      });
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
        });
      }
    }
  }

  void _notify(String message, {bool isError = false}) {
    if (!mounted) return;

    showCosmicSnackBar(context, message, isError: isError);
  }

  Future<void> _runAction(Future<void> Function() action) async {
    if (!mounted || _disabled) return;

    setState(() {
      _busy = true;
    });

    try {
      await action();
    } catch (error) {
      debugPrint('Deck action failed: ${error.runtimeType}');

      if (!mounted) return;

      _notify(
        'Unable to confirm the operation. '
        'Please check your connection.',
        isError: true,
      );

      // Reconcile the UI with the database.
      await _reload();
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  Future<bool> _confirm(String title, String message) async {
    final bool? result = await showCosmicConfirmDialog(
      context,
      title: title,
      message: message,
    );

    return result == true;
  }

  Future<void> _editDeck() => _runAction(() async {
    final DeckDraft? draft = await Navigator.of(context).push<DeckDraft>(
      MaterialPageRoute<DeckDraft>(
        builder: (_) => CreateDeckScreen(
          initialDeck: deck,
          onSubmit: (DeckDraft draft) => _repository.updateDeck(
            deckId: deck.id,
            title: draft.title,
            description: draft.description,
          ),
        ),
      ),
    );

    if (!mounted || draft == null) return;

    _notify('Deck updated successfully!');
    await _reload();
    widget.onProgressChanged?.call();
  });

  Future<void> _deleteDeck() => _runAction(() async {
    final bool confirmed = await _confirm(
      deck.isDeleting ? 'Resume deck deletion?' : 'Delete deck?',
      'This will delete "${deck.title}" and its '
      '${flashcards.length} flashcards. '
      'This action cannot be undone.',
    );

    if (!mounted || !confirmed) return;

    await _repository.deleteDeck(deck.id);

    if (!mounted) return;

    widget.onProgressChanged?.call();
    Navigator.of(context).pop();
  });

  Future<void> _addFlashcard() => _openFlashcardEditor();

  Future<void> _editFlashcard(Flashcard card) =>
      _openFlashcardEditor(card: card);

  Future<void> _openFlashcardEditor({Flashcard? card}) => _runAction(() async {
    final FlashcardDraft? draft = await Navigator.of(context)
        .push<FlashcardDraft>(
          MaterialPageRoute<FlashcardDraft>(
            builder: (_) => CreateFlashcardScreen(
              deckTitle: deck.title,
              initialCard: card,
              onSubmit: (FlashcardDraft draft) async {
                if (card == null) {
                  await _repository.createFlashcard(
                    deckId: deck.id,
                    front: draft.front,
                    back: draft.back,
                  );
                } else {
                  await _repository.updateFlashcard(
                    deckId: deck.id,
                    cardId: card.id,
                    front: draft.front,
                    back: draft.back,
                  );
                }
              },
            ),
          ),
        );

    if (!mounted || draft == null) return;

    _notify(
      card == null
          ? 'Flashcard added successfully!'
          : 'Flashcard updated successfully!',
    );

    await _reload();
    widget.onProgressChanged?.call();
  });

  Future<void> _deleteFlashcard(Flashcard card) => _runAction(() async {
    final bool confirmed = await _confirm(
      'Delete flashcard?',
      'Delete "${card.front}"? This action cannot be undone.',
    );

    if (!mounted || !confirmed) return;

    await _repository.deleteFlashcard(deckId: deck.id, cardId: card.id);

    if (!mounted) return;

    _notify('Flashcard deleted successfully!');
    await _reload();
    widget.onProgressChanged?.call();
  });

  Future<void> _startStudy() => _runAction(() async {
    final List<Flashcard> queue = SpacedRepetitionScheduler.orderForStudy(
      cards: flashcards,
      progress: _progress,
    );
    await _openStudySession(queue);
  });

  Future<void> _reviewDueCards() => _runAction(() async {
    final DateTime now = DateTime.now().toUtc();
    final Map<String, StudyProgress> progressByCard = <String, StudyProgress>{
      for (final StudyProgress item in _progress) item.cardId: item,
    };
    final List<Flashcard> dueCards = flashcards
        .where(
          (Flashcard card) =>
              SpacedRepetitionScheduler.isDue(progressByCard[card.id], now),
        )
        .toList(growable: false);
    final List<Flashcard> orderedDueCards =
        SpacedRepetitionScheduler.orderForStudy(
          cards: dueCards,
          progress: _progress,
          now: now,
        );

    if (orderedDueCards.isEmpty) {
      _notify('No cards are due right now.');
      return;
    }

    await _openStudySession(orderedDueCards);
  });

  Future<void> _reviewStillLearning() => _runAction(() async {
    final List<Flashcard> cards = await _repository.fetchCardsNeedingReview(
      deckId: deck.id,
    );

    if (!mounted) return;

    if (cards.isEmpty) {
      _notify('No cards currently need review.');
      await _reload();
      return;
    }

    await _openStudySession(cards);
  });

  Future<List<Flashcard>?> _selectBatch(List<Flashcard> cards) async {
    if (cards.length <= _sessionLimit) {
      return cards;
    }

    final int batchCount = (cards.length / _sessionLimit).ceil();
    final List<String> batchLabels = List<String>.generate(
      batchCount,
      (int i) =>
          'Batch ${i + 1}: Cards '
          '${i * _sessionLimit + 1}–'
          '${cards.skip(i * _sessionLimit).take(_sessionLimit).length + i * _sessionLimit}',
    );

    final int? selected = await showCosmicBatchDialog(
      context,
      title: 'Choose a study batch',
      subtitle: 'Up to $_sessionLimit cards per session.',
      batchLabels: batchLabels,
    );

    if (selected == null) return null;

    return cards.skip(selected * _sessionLimit).take(_sessionLimit).toList();
  }

  Future<void> _openStudySession(List<Flashcard> cards) async {
    if (cards.isEmpty || !mounted) return;

    final List<Flashcard>? selected = await _selectBatch(cards);

    if (!mounted || selected == null || selected.isEmpty) {
      return;
    }

    final String deckId = deck.id;
    final StudySessionController session = StudySessionController(
      deckId: deckId,
      cards: selected,
    );

    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => StudySessionScreen(
          deckTitle: deck.title,
          session: session,
          onSessionCompleted: (Map<String, StudyResult> results) async {
            await _repository.saveSessionResults(
              deckId: deckId,
              results: results,
              expectedCards: <String, Flashcard>{
                for (final Flashcard card in selected) card.id: card,
              },
            );
            widget.onProgressChanged?.call();
          },
        ),
      ),
    );

    if (!mounted) return;

    await _reload();
    widget.onProgressChanged?.call();
  }

  int get _gotIt => _progress
      .where((StudyProgress item) => item.lastResult == StudyResult.gotIt)
      .length;

  int get _stillLearning => _progress
      .where(
        (StudyProgress item) => item.lastResult == StudyResult.stillLearning,
      )
      .length;

  int get _notReviewed => flashcards.length - _progress.length;

  int get _dueNow {
    final DateTime now = DateTime.now().toUtc();
    final Map<String, StudyProgress> progressByCard = <String, StudyProgress>{
      for (final StudyProgress item in _progress) item.cardId: item,
    };
    return flashcards
        .where(
          (Flashcard card) =>
              SpacedRepetitionScheduler.isDue(progressByCard[card.id], now),
        )
        .length;
  }

  List<Flashcard> get _visibleCards {
    final String query = _cardSearch.trim().toLowerCase();
    final DateTime now = DateTime.now().toUtc();
    return flashcards
        .where((Flashcard card) {
          final bool matchesText =
              query.isEmpty ||
              card.front.toLowerCase().contains(query) ||
              card.back.toLowerCase().contains(query);
          if (!matchesText) return false;

          final StudyProgress? progress = _progressForCard(card.id);
          final bool isDue = SpacedRepetitionScheduler.isDue(progress, now);
          switch (_cardStatusFilter) {
            case _CardStatusFilter.all:
              return true;
            case _CardStatusFilter.newCards:
              return progress == null;
            case _CardStatusFilter.learning:
              return progress != null && progress.repetitionCount < 2 && !isDue;
            case _CardStatusFilter.due:
              return progress != null && isDue;
            case _CardStatusFilter.mastered:
              return progress != null && progress.intervalDays >= 21 && !isDue;
          }
        })
        .toList(growable: false);
  }

  StudyProgress? _progressForCard(String cardId) {
    for (final StudyProgress item in _progress) {
      if (item.cardId == cardId) return item;
    }
    return null;
  }

  String _scheduleLabel(Flashcard card) {
    final StudyProgress? progress = _progressForCard(card.id);
    if (progress == null) return 'New · due now';
    final DateTime? nextReviewAt = progress.nextReviewAt;
    if (nextReviewAt == null || !nextReviewAt.isAfter(DateTime.now().toUtc())) {
      return 'Due now';
    }
    final int days = nextReviewAt.difference(DateTime.now().toUtc()).inDays;
    final String due =
        'Due in ${days < 1 ? 1 : days} '
        '${days == 1 ? 'day' : 'days'}';
    if (progress.repetitionCount < 2) return 'Learning · $due';
    if (progress.intervalDays >= 21) return 'Mastered · $due';
    return 'Review · $due';
  }

  @override
  Widget build(BuildContext context) {
    return PopScope<void>(
      canPop: !_busy,
      child: CosmicBackground(
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: SafeArea(
            child: Column(
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 6),
                  child: Row(
                    children: <Widget>[
                      IconButton(
                        tooltip: 'Back',
                        onPressed: _busy
                            ? null
                            : () => Navigator.of(context).maybePop(),
                        style: IconButton.styleFrom(
                          backgroundColor: AppColors.cardSurface,
                          foregroundColor: AppColors.deepPlum,
                          fixedSize: const Size(44, 44),
                          padding: EdgeInsets.zero,
                        ),
                        icon: const Icon(Icons.chevron_left_rounded, size: 26),
                      ),
                      const Expanded(
                        child: Text(
                          'Flashcards',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 26,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.3,
                          ),
                        ),
                      ),
                      PopupMenuButton<String>(
                        key: const ValueKey('deck_options_menu'),
                        tooltip: 'Deck options',
                        enabled: !_busy,
                        color: AppColors.cardSurface,
                        elevation: 8,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(20),
                          side: const BorderSide(
                            color: AppColors.lavenderBorder,
                            width: 1.4,
                          ),
                        ),
                        onSelected: (String value) {
                          if (value == 'refresh') {
                            _reload();
                          } else if (value == 'edit') {
                            _editDeck();
                          } else if (value == 'delete') {
                            _deleteDeck();
                          }
                        },
                        itemBuilder: (_) => <PopupMenuEntry<String>>[
                          PopupMenuItem<String>(
                            value: 'refresh',
                            enabled: !_loading && !_busy,
                            child: const Row(
                              children: <Widget>[
                                Icon(
                                  Icons.refresh_rounded,
                                  size: 18,
                                  color: AppColors.primaryPurple,
                                ),
                                SizedBox(width: 10),
                                Text(
                                  'Refresh deck',
                                  style: TextStyle(
                                    color: AppColors.deepPlum,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          PopupMenuItem<String>(
                            value: 'edit',
                            enabled: !_mutationsDisabled,
                            child: const Row(
                              children: <Widget>[
                                Icon(
                                  Icons.edit_outlined,
                                  size: 18,
                                  color: AppColors.primaryPurple,
                                ),
                                SizedBox(width: 10),
                                Text(
                                  'Edit deck',
                                  style: TextStyle(
                                    color: AppColors.deepPlum,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          PopupMenuItem<String>(
                            value: 'delete',
                            enabled: !_disabled,
                            child: const Row(
                              children: <Widget>[
                                Icon(
                                  Icons.delete_outline_rounded,
                                  size: 18,
                                  color: AppColors.destructiveRed,
                                ),
                                SizedBox(width: 10),
                                Text(
                                  'Delete deck',
                                  style: TextStyle(
                                    color: AppColors.destructiveRed,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                        child: Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.16),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.more_horiz_rounded,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                Expanded(child: _buildBody()),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const Center(
        key: ValueKey('details_loading_state'),
        child: CircularProgressIndicator(color: Colors.white),
      );
    }

    if (_loadFailed) {
      return Center(
        key: const ValueKey('details_error_state'),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: CosmicCard(
            showBackPlate: false,
            borderRadius: 24,
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                CosmicIconBadge(
                  icon: Icons.error_outline_rounded,
                  tone: CosmicBadgeTone.rose,
                  size: 56,
                  iconSize: 28,
                  borderRadius: BorderRadius.circular(18),
                ),
                const SizedBox(height: 16),
                const Text(
                  'Unable to load this deck.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: AppColors.deepPlum,
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 18),
                FilledButton(
                  key: const ValueKey('retry_details_button'),
                  onPressed: _busy ? null : _reload,
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.primaryPurple,
                    foregroundColor: Colors.white,
                    minimumSize: const Size(140, 46),
                    shape: const StadiumBorder(),
                  ),
                  child: const Text(
                    'Retry',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return RefreshIndicator(
      color: AppColors.primaryPurple,
      backgroundColor: AppColors.cardSurface,
      onRefresh: () async {
        if (!_busy) await _reload();
      },
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(20, 10, 20, 36),
        children: <Widget>[
          _buildDeckHeader(),

          if (deck.isDeleting) ...<Widget>[
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppColors.destructiveRed.withValues(alpha: 0.18),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: AppColors.destructiveRed.withValues(alpha: 0.55),
                ),
              ),
              child: const Text(
                'Deck deletion is incomplete. '
                'Use Delete Deck again to resume cleanup.',
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                  fontSize: 13,
                ),
              ),
            ),
          ],

          const SizedBox(height: 18),

          _buildProgressCard(),

          if (flashcards.length > _sessionLimit)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(
                'Choose study batches of up to $_sessionLimit cards.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.8),
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),

          if (flashcards.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(
                'Add at least one flashcard to start studying.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.85),
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),

          const SizedBox(height: 22),

          Row(
            children: <Widget>[
              const Expanded(
                child: Text(
                  'Cards in this deck',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 19,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              Text(
                '${flashcards.length} '
                '${flashcards.length == 1 ? 'card' : 'cards'}',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.8),
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),

          const SizedBox(height: 14),

          if (flashcards.isNotEmpty) ...<Widget>[
            TextField(
              key: const ValueKey('card_search_field'),
              onChanged: (String value) => setState(() => _cardSearch = value),
              style: const TextStyle(color: AppColors.deepPlum),
              decoration: InputDecoration(
                hintText: 'Search questions and answers',
                prefixIcon: const Icon(Icons.search_rounded),
                filled: true,
                fillColor: AppColors.cardSurface,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(18),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
            const SizedBox(height: 8),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: _CardStatusFilter.values
                    .map((_CardStatusFilter filter) {
                      final String label = switch (filter) {
                        _CardStatusFilter.all => 'All',
                        _CardStatusFilter.newCards => 'New',
                        _CardStatusFilter.learning => 'Learning',
                        _CardStatusFilter.due => 'Due',
                        _CardStatusFilter.mastered => 'Mastered',
                      };
                      return Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: Text(label),
                          selected: _cardStatusFilter == filter,
                          onSelected: (_) =>
                              setState(() => _cardStatusFilter = filter),
                        ),
                      );
                    })
                    .toList(growable: false),
              ),
            ),
            const SizedBox(height: 8),
          ],

          if (flashcards.isEmpty)
            CosmicCard(
              showBackPlate: false,
              borderRadius: 24,
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 30),
              child: Column(
                children: <Widget>[
                  CosmicIconBadge(
                    icon: Icons.style_outlined,
                    tone: CosmicBadgeTone.violet,
                    size: 52,
                    iconSize: 26,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'No flashcards yet',
                    style: TextStyle(
                      color: AppColors.deepPlum,
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Tap + Add Card above to create your first question and answer.',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: AppColors.mutedPlum,
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
            )
          else if (_visibleCards.isEmpty)
            CosmicCard(
              showBackPlate: false,
              borderRadius: 24,
              padding: const EdgeInsets.all(20),
              child: Text(
                _cardSearch.isEmpty
                    ? 'No cards match this review status.'
                    : 'No cards match this search and review status.',
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: AppColors.mutedPlum,
                  fontWeight: FontWeight.w600,
                ),
              ),
            )
          else
            ...List<Widget>.generate(
              _visibleCards.length,
              (int index) => _buildFlashcardTile(_visibleCards[index], index),
            ),
        ],
      ),
    );
  }

  Widget _buildDeckHeader() {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                deck.title,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 26,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.3,
                  height: 1.15,
                ),
              ),
              if (deck.description.isNotEmpty) ...<Widget>[
                const SizedBox(height: 6),
                Text(
                  deck.description,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.84),
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(width: 10),
        Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: const <Widget>[
            FloatingTagPill(
              label: 'Flip and learn',
              dotColor: AppColors.goldAccent,
              tiltDegrees: -2.0,
            ),
            SizedBox(height: 8),
            FloatingTagPill(
              label: 'You got this',
              dotColor: AppColors.cosmicAqua,
              tiltDegrees: 2.0,
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildProgressCard() {
    final double fraction = flashcards.isEmpty
        ? 0.0
        : _gotIt / flashcards.length;
    final int percent = (fraction * 100).round();

    return CosmicEntrance(
      index: 0,
      child: CosmicCard(
        showBackPlate: true,
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                CosmicIconBadge(
                  icon: Icons.style_rounded,
                  tone: CosmicBadgeTone.violet,
                  size: 38,
                  iconSize: 19,
                  borderRadius: BorderRadius.circular(12),
                ),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    'Deck progress',
                    style: TextStyle(
                      color: AppColors.deepPlum,
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.softLavender,
                    borderRadius: BorderRadius.circular(AppSpacing.radiusPill),
                  ),
                  child: Text(
                    '${flashcards.length} '
                    '${flashcards.length == 1 ? 'card' : 'cards'}',
                    style: const TextStyle(
                      color: AppColors.primaryPurple,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    '$_gotIt of ${flashcards.length} learned',
                    style: const TextStyle(
                      color: AppColors.mutedPlum,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Text(
                  '$percent%',
                  style: const TextStyle(
                    color: AppColors.primaryPurple,
                    fontSize: 14.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(AppSpacing.radiusPill),
              child: LinearProgressIndicator(
                value: fraction,
                minHeight: 10,
                backgroundColor: AppColors.softLavender,
                valueColor: const AlwaysStoppedAnimation<Color>(
                  AppColors.primaryPurple,
                ),
              ),
            ),
            const SizedBox(height: 14),

            Row(
              children: <Widget>[
                Expanded(
                  child: _ProgressMiniStat(
                    label: 'Got It',
                    count: _gotIt,
                    background: AppColors.softLavender,
                    accent: AppColors.positiveMint,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _ProgressMiniStat(
                    label: 'Still Learning',
                    count: _stillLearning,
                    background: AppColors.warmCream,
                    accent: AppColors.warmCreamForeground,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: _ProgressMiniStat(
                    label: 'Not Reviewed',
                    count: _notReviewed,
                    background: AppColors.softLavender,
                    accent: AppColors.mutedPlum,
                  ),
                ),
              ],
            ),

            const SizedBox(height: 16),

            Row(
              children: <Widget>[
                Expanded(
                  flex: 3,
                  child: FilledButton(
                    key: const ValueKey('start_study_button'),
                    onPressed: _mutationsDisabled || flashcards.isEmpty
                        ? null
                        : _startStudy,
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.primaryPurple,
                      foregroundColor: Colors.white,
                      disabledBackgroundColor: AppColors.primaryPurple
                          .withValues(alpha: 0.35),
                      disabledForegroundColor: Colors.white.withValues(
                        alpha: 0.75,
                      ),
                      minimumSize: const Size(0, 50),
                      shape: const StadiumBorder(),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                    ),
                    child: const FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        'Study Deck',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 2,
                  child: FilledButton(
                    key: const ValueKey('add_flashcard_button'),
                    onPressed: _mutationsDisabled ? null : _addFlashcard,
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.warmCream,
                      foregroundColor: AppColors.warmCreamForeground,
                      disabledBackgroundColor: AppColors.warmCream.withValues(
                        alpha: 0.5,
                      ),
                      disabledForegroundColor: AppColors.warmCreamForeground
                          .withValues(alpha: 0.5),
                      minimumSize: const Size(0, 50),
                      shape: const StadiumBorder(),
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                    ),
                    child: const FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        '+ Add Card',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),

            const SizedBox(height: 10),

            OutlinedButton.icon(
              key: const ValueKey('review_due_cards_button'),
              onPressed: _mutationsDisabled || _dueNow == 0
                  ? null
                  : _reviewDueCards,
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.primaryPurple,
                side: BorderSide(
                  color: _dueNow > 0
                      ? AppColors.lavenderBorder
                      : AppColors.lavenderBorder.withValues(alpha: 0.5),
                ),
                minimumSize: const Size.fromHeight(44),
                shape: const StadiumBorder(),
              ),
              icon: const Icon(Icons.event_repeat_rounded, size: 18),
              label: Text(
                'Review Due Now ($_dueNow)',
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),

            const SizedBox(height: 8),

            OutlinedButton.icon(
              key: const ValueKey('review_still_learning_button'),
              onPressed: _mutationsDisabled || _stillLearning == 0
                  ? null
                  : _reviewStillLearning,
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.primaryPurple,
                side: BorderSide(
                  color: _stillLearning > 0
                      ? AppColors.lavenderBorder
                      : AppColors.lavenderBorder.withValues(alpha: 0.5),
                ),
                minimumSize: const Size.fromHeight(44),
                shape: const StadiumBorder(),
              ),
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: Text(
                'Review Still Learning ($_stillLearning)',
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),

            const SizedBox(height: 10),

            OutlinedButton.icon(
              key: const ValueKey('study_tools_button'),
              onPressed: _mutationsDisabled
                  ? null
                  : () => Navigator.of(context).push<void>(
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            StudyToolsScreen(repository: _repository),
                      ),
                    ),
              icon: const Icon(Icons.timer_outlined, size: 18),
              label: const Text('Pomodoro, reminders & streaks'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFlashcardTile(Flashcard card, int index) {
    final bool warmBadge = index.isOdd;
    final Color badgeBg = warmBadge
        ? AppColors.warmCream
        : AppColors.softLavender;
    final Color badgeFg = warmBadge
        ? AppColors.warmCreamForeground
        : AppColors.primaryPurple;

    return CosmicEntrance(
      key: ValueKey<String>('flashcard_entrance_${card.id}'),
      index: index + 1,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: CosmicCard(
          key: ValueKey(card.id),
          showBackPlate: false,
          borderRadius: 24,
          padding: const EdgeInsets.fromLTRB(16, 16, 10, 16),
          onTap: _mutationsDisabled ? null : () => _editFlashcard(card),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: <Widget>[
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: badgeBg,
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: Text(
                  '${index + 1}',
                  style: TextStyle(
                    color: badgeFg,
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      card.front,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AppColors.deepPlum,
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                        height: 1.25,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      card.back,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AppColors.mutedPlum,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500,
                        height: 1.35,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      _scheduleLabel(card),
                      style: const TextStyle(
                        color: AppColors.primaryPurple,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
              PopupMenuButton<String>(
                tooltip: 'Flashcard actions',
                enabled: !_mutationsDisabled,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                icon: const Icon(
                  Icons.more_horiz_rounded,
                  color: AppColors.primaryPurple,
                ),
                color: AppColors.cardSurface,
                elevation: 8,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                  side: const BorderSide(
                    color: AppColors.lavenderBorder,
                    width: 1.4,
                  ),
                ),
                onSelected: (String value) {
                  if (value == 'edit') {
                    _editFlashcard(card);
                  } else if (value == 'delete') {
                    _deleteFlashcard(card);
                  }
                },
                itemBuilder: (_) => const <PopupMenuEntry<String>>[
                  PopupMenuItem<String>(
                    value: 'edit',
                    child: Row(
                      children: <Widget>[
                        Icon(
                          Icons.edit_outlined,
                          size: 18,
                          color: AppColors.primaryPurple,
                        ),
                        SizedBox(width: 10),
                        Text(
                          'Edit',
                          style: TextStyle(
                            color: AppColors.deepPlum,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  PopupMenuItem<String>(
                    value: 'delete',
                    child: Row(
                      children: <Widget>[
                        Icon(
                          Icons.delete_outline_rounded,
                          size: 18,
                          color: AppColors.destructiveRed,
                        ),
                        SizedBox(width: 10),
                        Text(
                          'Delete',
                          style: TextStyle(
                            color: AppColors.destructiveRed,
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
    );
  }
}

class _ProgressMiniStat extends StatelessWidget {
  const _ProgressMiniStat({
    required this.label,
    required this.count,
    required this.background,
    required this.accent,
  });

  final String label;
  final int count;
  final Color background;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        children: <Widget>[
          Text(
            '$count',
            key: ValueKey('progress_$label'),
            style: TextStyle(
              color: accent,
              fontSize: 15,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 2),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              label,
              style: const TextStyle(
                color: AppColors.mutedPlum,
                fontSize: 10.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
