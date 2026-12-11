import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/widgets/cosmic_widgets.dart';
import '../../data/repositories/mock_study_repository.dart';
import '../../domain/models/deck.dart';
import '../../domain/repositories/study_repository.dart';
import '../../domain/services/pomodoro_timer_controller.dart';
import 'create_deck_screen.dart';
import 'deck_details_screen.dart';
import 'csv_flashcard_import_screen.dart';
import 'study_tools_screen.dart';

enum _DecksView { active, archived, trash }

/// Cosmic Purple Study / Deck Library screen: greeting + mascot header,
/// `"Featured deck"` hero card, `"Study Decks"` list, and deck cards.
class DeckLibraryScreen extends StatefulWidget {
  final StudyRepository? repository;
  final String? subjectId;
  final Widget Function(BuildContext, Deck)? detailsBuilder;
  final VoidCallback? onOpenStudyTools;
  final VoidCallback? onDataChanged;
  final bool showBackground;

  const DeckLibraryScreen({
    super.key,
    this.onOpenStudyTools,
    this.onDataChanged,
    this.showBackground = true,
  }) : repository = null,
       subjectId = null,
       detailsBuilder = null;

  const DeckLibraryScreen.withRepository({
    super.key,
    required StudyRepository this.repository,
    required String this.subjectId,
    this.detailsBuilder,
    this.onOpenStudyTools,
    this.onDataChanged,
    this.showBackground = true,
  });

  @override
  State<DeckLibraryScreen> createState() => DeckLibraryScreenState();
}

class DeckLibraryScreenState extends State<DeckLibraryScreen> {
  late final StudyRepository _repository;
  late final String _subjectId;
  late final Widget Function(BuildContext, Deck) _detailsBuilder;

  final TextEditingController _searchController = TextEditingController();
  final ValueNotifier<double> _scrollOffsetNotifier = ValueNotifier<double>(
    0.0,
  );

  List<Deck> _decks = const <Deck>[];
  Map<String, int> _cardCounts = const <String, int>{};

  String _searchQuery = '';
  _DecksView _decksView = _DecksView.active;
  bool _showFilterSearch = false;

  bool _isLoading = false;
  bool _isNavigating = false;
  bool _hasError = false;

  bool get _isBusy => _isLoading || _isNavigating;

  int get _totalCardCount =>
      _cardCounts.values.fold(0, (int total, int count) => total + count);

  @override
  void initState() {
    super.initState();

    _repository = widget.repository ?? MockStudyRepository();
    _subjectId = widget.subjectId ?? 'mock-subject';
    _detailsBuilder =
        widget.detailsBuilder ??
        (_, Deck deck) => DeckDetailsScreen.withRepository(
          deck: deck,
          repository: _repository,
          onProgressChanged: widget.onDataChanged,
        );

    _loadDecks();
  }

  @override
  void dispose() {
    _searchController.dispose();
    _scrollOffsetNotifier.dispose();
    super.dispose();
  }

  Future<void> _loadDecks() async {
    if (!mounted || _isLoading) {
      return;
    }

    setState(() {
      _isLoading = true;
      _hasError = false;
    });

    try {
      await _repository.purgeExpiredDeckTrash();
      final List<Deck> decks = await _repository.fetchDecks();

      if (!mounted) {
        return;
      }

      final List<MapEntry<String, int>> entries = await Future.wait(
        decks.map((Deck deck) async {
          final cards = await _repository.fetchFlashcards(deckId: deck.id);
          return MapEntry<String, int>(deck.id, cards.length);
        }),
      );

      if (!mounted) {
        return;
      }

      setState(() {
        _decks = List<Deck>.unmodifiable(decks);
        _cardCounts = Map<String, int>.unmodifiable(
          Map<String, int>.fromEntries(entries),
        );
        _isLoading = false;
      });
    } catch (error) {
      debugPrint('Deck library load failed: ${error.runtimeType}');

      if (!mounted) {
        return;
      }

      setState(() {
        _hasError = true;
        _isLoading = false;
      });
    }
  }

  /// Active repository backing this deck library.
  StudyRepository get repository => _repository;

  /// Active subject identifier used when creating decks from this library.
  String get subjectId => _subjectId;

  /// Reloads decks and card counts from [_repository].
  Future<void> reloadDecks() => _loadDecks();

  /// Opens the Create Deck flow from external triggers (e.g. Quick Actions).
  Future<void> openCreateDeck() => _createDeck();

  Future<void> _createDeck() async {
    if (_isBusy || _hasError) {
      return;
    }

    setState(() {
      _isNavigating = true;
    });

    try {
      final DeckDraft? draft = await Navigator.of(context).push<DeckDraft>(
        MaterialPageRoute<DeckDraft>(
          builder: (_) => CreateDeckScreen(
            onSubmit: (DeckDraft draft) async {
              await _repository.createDeck(
                subjectId: _subjectId,
                title: draft.title,
                description: draft.description,
              );
            },
          ),
        ),
      );

      if (!mounted || draft == null) {
        return;
      }

      _searchController.clear();

      setState(() {
        _searchQuery = '';
      });

      showCosmicSnackBar(context, 'Deck created successfully!');

      // Reload only after confirmed creation.
      await _loadDecks();
      widget.onDataChanged?.call();
    } finally {
      if (mounted) {
        setState(() {
          _isNavigating = false;
        });
      }
    }
  }

  Future<void> _shareDeck(Deck deck) async {
    if (_isBusy || _hasError) return;
    setState(() => _isNavigating = true);
    try {
      final String code = await _repository.createDeckShare(deck.id);
      await Clipboard.setData(ClipboardData(text: code));
      if (mounted) {
        showCosmicSnackBar(context, 'Share code $code copied to clipboard.');
      }
    } catch (_) {
      if (mounted) {
        showCosmicSnackBar(
          context,
          'Could not share this deck. It may be archived or too large.',
          isError: true,
        );
      }
    } finally {
      if (mounted) setState(() => _isNavigating = false);
    }
  }

  Future<void> _importSharedDeck() async {
    final TextEditingController controller = TextEditingController();
    final String? code = await showDialog<String>(
      context: context,
      builder: (BuildContext dialogContext) => AlertDialog(
        title: const Text('Import a shared deck'),
        content: TextField(
          controller: controller,
          textCapitalization: TextCapitalization.characters,
          maxLength: 8,
          decoration: const InputDecoration(
            labelText: '8-character share code',
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(dialogContext).pop(controller.text.trim()),
            child: const Text('Import'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (!mounted || code == null || code.trim().isEmpty) return;

    setState(() => _isNavigating = true);
    try {
      await _repository.importSharedDeck(code: code, subjectId: _subjectId);
      if (!mounted) return;
      await _loadDecks();
      widget.onDataChanged?.call();
      if (mounted) {
        showCosmicSnackBar(context, 'Shared deck imported successfully.');
      }
    } catch (_) {
      if (mounted) {
        showCosmicSnackBar(
          context,
          'Could not import that share code. Check the code and try again.',
          isError: true,
        );
      }
    } finally {
      if (mounted) setState(() => _isNavigating = false);
    }
  }

  Future<void> _importCsv() async {
    if (_isBusy || _hasError) return;
    setState(() => _isNavigating = true);
    try {
      final PlatformFile? file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: <String>['csv'],
      );
      if (file == null || !mounted) return;

      final int? byteLength = file.lengthSync() ?? await file.length();
      if (!mounted) return;
      if (byteLength != null && byteLength > 2 * 1024 * 1024) {
        showCosmicSnackBar(
          context,
          'CSV files must be 2 MB or smaller.',
          isError: true,
        );
        return;
      }
      final String csvText = utf8.decode(await file.readAsBytes());
      if (!mounted) return;
      if (csvText.trim().isEmpty) {
        showCosmicSnackBar(context, 'This CSV file is empty.', isError: true);
        return;
      }

      final String? importedDeckId = await Navigator.of(context).push<String>(
        MaterialPageRoute<String>(
          builder: (BuildContext context) => CsvFlashcardImportScreen(
            repository: _repository,
            subjectId: _subjectId,
            csvText: csvText,
            fileName: file.name,
          ),
        ),
      );
      if (!mounted || importedDeckId == null) return;
      _searchController.clear();
      setState(() => _searchQuery = '');
      showCosmicSnackBar(context, 'CSV flashcard deck imported successfully!');
      await _loadDecks();
      widget.onDataChanged?.call();
    } catch (_) {
      if (mounted) {
        showCosmicSnackBar(
          context,
          'Could not read this CSV file. Check its encoding and try again.',
          isError: true,
        );
      }
    } finally {
      if (mounted) setState(() => _isNavigating = false);
    }
  }

  void _replaceDeck(Deck deck, Deck updated) {
    final int index = _decks.indexWhere((Deck item) => item.id == deck.id);
    if (index != -1) {
      setState(() {
        final List<Deck> next = List<Deck>.of(_decks);
        next[index] = updated;
        _decks = List<Deck>.unmodifiable(next);
      });
    }
  }

  Future<void> _archiveDeck(Deck deck, bool archived) async {
    try {
      await _repository.archiveDeck(deckId: deck.id, archived: archived);
      if (!mounted) return;
      _replaceDeck(
        deck,
        deck.copyWith(isArchived: archived, updatedAt: DateTime.now()),
      );
      widget.onDataChanged?.call();
    } catch (_) {
      if (mounted) {
        showCosmicSnackBar(
          context,
          'Could not update this deck.',
          isError: true,
        );
      }
    }
  }

  Future<void> _moveDeckToTrash(Deck deck) async {
    final bool? confirmed = await showCosmicConfirmDialog(
      context,
      title: 'Move deck to Trash?',
      message: 'You can restore this deck for 30 days.',
    );
    if (!mounted || confirmed != true) return;
    try {
      final DateTime purgeAt = await _repository.moveDeckToTrash(deck.id);
      if (!mounted) return;
      _replaceDeck(
        deck,
        deck.copyWith(
          isArchived: false,
          deletedAt: DateTime.now().toUtc(),
          purgeAt: purgeAt,
          updatedAt: DateTime.now(),
        ),
      );
      widget.onDataChanged?.call();
    } catch (_) {
      if (mounted) {
        showCosmicSnackBar(
          context,
          'Could not move this deck to Trash.',
          isError: true,
        );
      }
    }
  }

  Future<void> _restoreDeck(Deck deck) async {
    try {
      await _repository.restoreDeck(deck.id);
      if (!mounted) return;
      _replaceDeck(
        deck,
        deck.copyWith(
          isArchived: false,
          clearDeletedAt: true,
          clearPurgeAt: true,
          updatedAt: DateTime.now(),
        ),
      );
      widget.onDataChanged?.call();
    } catch (_) {
      if (mounted) {
        showCosmicSnackBar(
          context,
          'Could not restore this deck.',
          isError: true,
        );
      }
    }
  }

  Future<void> _deleteDeckPermanently(Deck deck) async {
    final bool? confirmed = await showCosmicConfirmDialog(
      context,
      title: 'Delete permanently?',
      message: 'This deck and its cards cannot be recovered.',
    );
    if (!mounted || confirmed != true) return;
    try {
      await _repository.deleteDeck(deck.id);
      if (mounted) {
        _decks = _decks.where((Deck item) => item.id != deck.id).toList();
        _cardCounts = Map<String, int>.of(_cardCounts)..remove(deck.id);
        setState(() {});
        widget.onDataChanged?.call();
      }
    } catch (_) {
      if (mounted) {
        showCosmicSnackBar(
          context,
          'Could not delete this deck.',
          isError: true,
        );
      }
    }
  }

  Future<void> _openDeck(Deck deck) async {
    if (_isBusy || _hasError) {
      return;
    }

    setState(() {
      _isNavigating = true;
    });

    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (BuildContext context) => _detailsBuilder(context, deck),
        ),
      );

      if (!mounted) {
        return;
      }

      // Refresh after any changes in Deck Details.
      await _loadDecks();
      widget.onDataChanged?.call();
    } finally {
      if (mounted) {
        setState(() {
          _isNavigating = false;
        });
      }
    }
  }

  void _toggleFilterSearch() {
    setState(() {
      _showFilterSearch = !_showFilterSearch;
      if (!_showFilterSearch && _searchQuery.isNotEmpty) {
        _searchController.clear();
        _searchQuery = '';
      }
    });
  }

  Future<void> _openStudyTools() async {
    if (widget.onOpenStudyTools != null) {
      widget.onOpenStudyTools!();
      return;
    }
    PomodoroTimerController.instance.attachRepository(_repository);
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => StudyToolsScreen(repository: _repository),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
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
          child: RefreshIndicator(
            color: AppColors.primaryPurple,
            backgroundColor: AppColors.cardSurface,
            onRefresh: _loadDecks,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 116),
              children: <Widget>[
                _StudyHeader(onOpenStudyTools: _openStudyTools),
                const SizedBox(height: 16),
                ..._buildBodySections(),
              ],
            ),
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

  List<Widget> _buildBodySections() {
    if (_isLoading) {
      return <Widget>[
        _buildSectionHeader(),
        const SizedBox(height: 44),
        const Center(
          key: ValueKey('library_loading_state'),
          child: CircularProgressIndicator(color: Colors.white),
        ),
      ];
    }

    if (_hasError) {
      return <Widget>[
        _buildSectionHeader(),
        const SizedBox(height: 18),
        _buildErrorState(),
      ];
    }

    final String query = _searchQuery.trim().toLowerCase();
    final List<Deck> filteredDecks = _decks.where((Deck deck) {
      final bool matchesView = switch (_decksView) {
        _DecksView.active => !deck.isInTrash && !deck.isArchived,
        _DecksView.archived => !deck.isInTrash && deck.isArchived,
        _DecksView.trash => deck.isInTrash,
      };
      return matchesView &&
          (deck.title.toLowerCase().contains(query) ||
              deck.description.toLowerCase().contains(query));
    }).toList();

    final Deck? featuredDeck = _decks.cast<Deck?>().firstWhere(
      (Deck? deck) => deck != null && !deck.isArchived && !deck.isInTrash,
      orElse: () => null,
    );

    return <Widget>[
      if (featuredDeck != null) ...<Widget>[
        _buildFeaturedDeckCard(featuredDeck),
        const SizedBox(height: 22),
      ],

      _buildSectionHeader(),
      const SizedBox(height: 10),
      Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          Expanded(
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              children: <Widget>[
                _deckViewChip('Decks', _DecksView.active),
                _deckViewChip('Archive', _DecksView.archived),
                _deckViewChip('Trash', _DecksView.trash),
              ],
            ),
          ),
          const SizedBox(width: 8),
          FilledButton(
            key: const ValueKey('study_filter_button'),
            onPressed: _toggleFilterSearch,
            style: FilledButton.styleFrom(
              backgroundColor: _showFilterSearch
                  ? AppColors.warmCream
                  : AppColors.cardSurface,
              foregroundColor: _showFilterSearch
                  ? AppColors.warmCreamForeground
                  : AppColors.deepPlum,
              minimumSize: const Size(0, 34),
              padding: const EdgeInsets.symmetric(horizontal: 14),
              shape: const StadiumBorder(),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Text(
              'Filter',
              textAlign: TextAlign.center,
              maxLines: 1,
              softWrap: false,
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
      const SizedBox(height: 6),
      Text(
        '${_decks.length} ${_decks.length == 1 ? 'Deck' : 'Decks'} • '
        '$_totalCardCount flashcards to explore',
        style: TextStyle(
          color: Colors.white.withValues(alpha: 0.78),
          fontSize: 13,
          fontWeight: FontWeight.w600,
        ),
      ),

      if (_showFilterSearch) ...<Widget>[
        const SizedBox(height: 14),
        Container(
          height: 50,
          decoration: BoxDecoration(
            color: AppColors.cardSurface,
            borderRadius: BorderRadius.circular(AppSpacing.radiusPill),
            boxShadow: <BoxShadow>[
              BoxShadow(
                color: AppColors.cosmicGradientBottom.withValues(alpha: 0.22),
                blurRadius: 14,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: TextField(
            key: const ValueKey('deck_search_field'),
            controller: _searchController,
            onChanged: (String value) {
              setState(() {
                _searchQuery = value;
              });
            },
            style: const TextStyle(
              color: AppColors.deepPlum,
              fontSize: 14.5,
              fontWeight: FontWeight.w600,
            ),
            decoration: InputDecoration(
              hintText: 'Search your decks...',
              hintStyle: const TextStyle(
                color: AppColors.mutedPlum,
                fontSize: 14.5,
                fontWeight: FontWeight.w500,
              ),
              prefixIcon: const Icon(
                Icons.search_rounded,
                color: AppColors.primaryPurple,
                size: 20,
              ),
              suffixIcon: _searchQuery.isEmpty
                  ? null
                  : IconButton(
                      onPressed: () {
                        _searchController.clear();
                        setState(() => _searchQuery = '');
                      },
                      icon: const Icon(
                        Icons.close_rounded,
                        color: AppColors.mutedPlum,
                        size: 18,
                      ),
                    ),
              filled: false,
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 14,
              ),
            ),
          ),
        ),
      ],

      const SizedBox(height: 16),

      if (filteredDecks.isEmpty)
        _buildEmptyState()
      else
        _buildAdaptiveDeckGrid(filteredDecks),
    ];
  }

  Widget _buildAdaptiveDeckGrid(List<Deck> decks) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final int columns = constraints.maxWidth >= 980
            ? 3
            : constraints.maxWidth >= 620
            ? 2
            : 1;
        const double spacing = 12;
        final double itemWidth =
            (constraints.maxWidth - spacing * (columns - 1)) / columns;
        return Wrap(
          spacing: spacing,
          runSpacing: 2,
          children: <Widget>[
            for (int index = 0; index < decks.length; index++)
              SizedBox(
                width: itemWidth,
                child: _buildDeckCard(decks[index], index),
              ),
          ],
        );
      },
    );
  }

  Widget _deckViewChip(String label, _DecksView view) {
    final bool isSelected = _decksView == view;
    return FilterChip(
      label: Text(label),
      selected: isSelected,
      onSelected: (_) => setState(() => _decksView = view),
      showCheckmark: true,
      checkmarkColor: Colors.white,
      selectedColor: AppColors.primaryPurple,
      backgroundColor: AppColors.softLavender,
      side: BorderSide(
        color: isSelected ? AppColors.primaryPurple : AppColors.lavenderBorder,
      ),
      labelStyle: TextStyle(
        color: isSelected ? Colors.white : AppColors.deepPlum,
        fontSize: 13,
        fontWeight: FontWeight.w700,
      ),
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
  }

  Widget _buildSectionHeader() {
    return Row(
      children: <Widget>[
        const Expanded(
          child: Text(
            'Study Decks',
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: Colors.white,
              fontSize: 20,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.2,
            ),
          ),
        ),
        const SizedBox(width: 8),
        IconButton(
          key: const ValueKey('refresh_library_button'),
          tooltip: 'Refresh library',
          onPressed: _isBusy ? null : _loadDecks,
          style: IconButton.styleFrom(
            backgroundColor: Colors.white.withValues(alpha: 0.14),
            foregroundColor: Colors.white,
            disabledForegroundColor: Colors.white.withValues(alpha: 0.35),
            fixedSize: const Size(34, 34),
            minimumSize: const Size(34, 34),
            padding: EdgeInsets.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          icon: const Icon(Icons.refresh_rounded, size: 18),
        ),
        const SizedBox(width: 6),
        PopupMenuButton<String>(
          tooltip: 'Import flashcards',
          enabled: !_isBusy && !_hasError,
          padding: EdgeInsets.zero,
          onSelected: (String value) {
            if (value == 'csv') {
              unawaited(_importCsv());
            } else {
              unawaited(_importSharedDeck());
            }
          },
          itemBuilder: (BuildContext context) => const <PopupMenuEntry<String>>[
            PopupMenuItem<String>(
              value: 'csv',
              child: Text('Import from CSV file'),
            ),
            PopupMenuItem<String>(
              value: 'share_code',
              child: Text('Import with share code'),
            ),
          ],
          style: IconButton.styleFrom(
            backgroundColor: Colors.white.withValues(alpha: 0.14),
            foregroundColor: Colors.white,
            fixedSize: const Size(34, 34),
            minimumSize: const Size(34, 34),
            padding: EdgeInsets.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          icon: const Icon(Icons.file_open_outlined, size: 18),
        ),
        const SizedBox(width: 6),
        FilledButton(
          key: const ValueKey('create_deck_button'),
          onPressed: _isBusy || _hasError ? null : _createDeck,
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.primaryPurple,
            foregroundColor: Colors.white,
            disabledBackgroundColor: AppColors.primaryPurple.withValues(
              alpha: 0.4,
            ),
            disabledForegroundColor: Colors.white.withValues(alpha: 0.6),
            minimumSize: const Size(0, 36),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            shape: const StadiumBorder(),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          child: const Text(
            '+ New Deck',
            maxLines: 1,
            softWrap: false,
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
          ),
        ),
      ],
    );
  }

  Widget _buildFeaturedDeckCard(Deck deck) {
    final int cardCount = _cardCounts[deck.id] ?? 0;
    final String subtitle = deck.description.isNotEmpty
        ? '${deck.description} · $cardCount ${cardCount == 1 ? 'card' : 'cards'}'
        : '$cardCount ${cardCount == 1 ? 'card' : 'cards'}';

    return CosmicEntrance(
      index: 0,
      child: CosmicCard(
        key: const ValueKey('featured_deck_card'),
        showBackPlate: true,
        enableShimmer: true,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
        onTap: _isBusy ? null : () => _openDeck(deck),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Text(
                    'Featured deck',
                    style: TextStyle(
                      color: AppColors.mutedPlum,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    deck.title,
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
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: AppColors.mutedPlum,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 14),
            Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Material(
                  color: AppColors.primaryPurple,
                  shape: const CircleBorder(),
                  elevation: 4,
                  shadowColor: AppColors.primaryPurple.withValues(alpha: 0.45),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    key: const ValueKey('featured_deck_play_button'),
                    onTap: _isBusy ? null : () => _openDeck(deck),
                    child: const SizedBox(
                      width: 52,
                      height: 52,
                      child: Icon(
                        Icons.play_arrow_rounded,
                        color: Colors.white,
                        size: 30,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Study',
                  style: TextStyle(
                    color: AppColors.primaryPurple,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDeckCard(Deck deck, int index) {
    final int cardCount = _cardCounts[deck.id] ?? 0;

    return CosmicEntrance(
      key: ValueKey<String>('deck_entrance_${deck.id}'),
      index: index + 1,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: CosmicCard(
          key: ValueKey('library_deck_${deck.id}'),
          showBackPlate: false,
          borderRadius: 24,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
          onTap: _isBusy || deck.isInTrash ? null : () => _openDeck(deck),
          child: Row(
            children: <Widget>[
              CosmicIconBadge(
                icon: Icons.style_rounded,
                tone: CosmicBadgeTone.forIndex(index),
                size: 50,
                iconSize: 24,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      deck.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AppColors.deepPlum,
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 3),
                    if (deck.description.isNotEmpty) ...<Widget>[
                      Text(
                        deck.description,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: AppColors.mutedPlum,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      const SizedBox(height: 2),
                    ],
                    Text(
                      '$cardCount ${cardCount == 1 ? 'card' : 'cards'}',
                      style: const TextStyle(
                        color: AppColors.primaryPurple,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              if (!deck.isInTrash)
                FilledButton(
                  onPressed: _isBusy ? null : () => _openDeck(deck),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.primaryPurple,
                    foregroundColor: Colors.white,
                    minimumSize: const Size(0, 38),
                    padding: const EdgeInsets.symmetric(horizontal: 18),
                    shape: const StadiumBorder(),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: const Text(
                    'Study',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                ),
              PopupMenuButton<String>(
                tooltip: 'Deck actions',
                onSelected: (String value) {
                  if (value == 'archive') {
                    _archiveDeck(deck, true);
                  } else if (value == 'unarchive') {
                    _archiveDeck(deck, false);
                  } else if (value == 'trash') {
                    _moveDeckToTrash(deck);
                  } else if (value == 'share') {
                    _shareDeck(deck);
                  } else if (value == 'restore') {
                    _restoreDeck(deck);
                  } else if (value == 'delete') {
                    _deleteDeckPermanently(deck);
                  }
                },
                itemBuilder: (BuildContext context) => <PopupMenuEntry<String>>[
                  if (deck.isInTrash) ...<PopupMenuEntry<String>>[
                    const PopupMenuItem<String>(
                      value: 'restore',
                      child: Text('Restore deck'),
                    ),
                    const PopupMenuItem<String>(
                      value: 'delete',
                      child: Text('Delete permanently'),
                    ),
                  ] else ...<PopupMenuEntry<String>>[
                    PopupMenuItem<String>(
                      value: deck.isArchived ? 'unarchive' : 'archive',
                      child: Text(deck.isArchived ? 'Unarchive' : 'Archive'),
                    ),
                    const PopupMenuItem<String>(
                      value: 'share',
                      child: Text('Create share code'),
                    ),
                    const PopupMenuItem<String>(
                      value: 'trash',
                      child: Text('Move to Trash'),
                    ),
                  ],
                ],
                icon: const Icon(
                  Icons.more_vert_rounded,
                  color: AppColors.primaryPurple,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyState() {
    return CosmicCard(
      showBackPlate: false,
      borderRadius: 24,
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 34),
      child: Column(
        children: <Widget>[
          CosmicIconBadge(
            icon: _decks.isEmpty
                ? Icons.style_outlined
                : Icons.search_off_rounded,
            tone: CosmicBadgeTone.violet,
            size: 56,
            iconSize: 28,
            borderRadius: BorderRadius.circular(18),
          ),
          const SizedBox(height: 14),
          Text(
            _decks.isEmpty ? 'No decks yet' : 'No decks found',
            key: const ValueKey('library_empty_state'),
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: AppColors.deepPlum,
              fontSize: 18,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            _decks.isEmpty
                ? 'Create your first study deck to start flipping flashcards.'
                : 'Try another search term to find your deck.',
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: AppColors.mutedPlum,
              fontSize: 13.5,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorState() {
    return CosmicCard(
      key: const ValueKey('library_error_state'),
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
            'Unable to load your decks',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: AppColors.deepPlum,
              fontSize: 20,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 8),
          const Text(
            'Check your connection and try again.',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: AppColors.mutedPlum,
              fontSize: 14,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 20),
          FilledButton(
            key: const ValueKey('retry_library_button'),
            onPressed: _isBusy ? null : _loadDecks,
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
    );
  }
}

class _StudyHeader extends StatelessWidget {
  const _StudyHeader({required this.onOpenStudyTools});

  final VoidCallback onOpenStudyTools;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text(
                "Let's go\nStudy!",
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 30,
                  fontWeight: FontWeight.w800,
                  height: 1.15,
                  letterSpacing: -0.4,
                ),
              ),
              const SizedBox(height: 10),
              Material(
                color: AppColors.warmCream,
                borderRadius: BorderRadius.circular(AppSpacing.radiusPill),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  key: const ValueKey('study_pomodoro_streaks_chip'),
                  onTap: onOpenStudyTools,
                  borderRadius: BorderRadius.circular(AppSpacing.radiusPill),
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Icon(
                          Icons.timer_rounded,
                          color: AppColors.warmGold,
                          size: 16,
                        ),
                        SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            'Pomodoro & Streaks',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: AppColors.warmCreamForeground,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        SizedBox(width: 2),
                        Icon(
                          Icons.chevron_right_rounded,
                          color: AppColors.warmCreamForeground,
                          size: 16,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        SizedBox(
          width: 122,
          height: 106,
          child: Stack(
            alignment: Alignment.center,
            clipBehavior: Clip.none,
            children: const <Widget>[
              OwliMascotBadge.header(),
              Positioned(
                left: -14,
                top: 10,
                child: _StudyHeaderPill(
                  label: 'Keep it up!',
                  dotColor: AppColors.goldAccent,
                  tiltDegrees: -3.0,
                ),
              ),
              Positioned(
                right: -6,
                bottom: 4,
                child: _StudyHeaderPill(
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

class _StudyHeaderPill extends StatelessWidget {
  const _StudyHeaderPill({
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
