import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_typography.dart';
import '../../../../core/widgets/cosmic_widgets.dart';
import '../../../notes/domain/models/note_item.dart';
import '../../domain/services/ai_study_service.dart';

class AiStudyScreen extends StatelessWidget {
  const AiStudyScreen({
    super.key,
    required this.note,
    required this.service,
  });

  final NoteItem note;
  final AiStudyService service;

  @override
  Widget build(BuildContext context) {
    final String heading = note.title.isEmpty ? 'AI Study Tools' : note.title;
    return DefaultTabController(
      length: 3,
      child: CosmicBackground(
        child: Scaffold(
          backgroundColor: Colors.transparent,
          body: SafeArea(
            child: Column(
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 16, 10),
                  child: Row(
                    children: <Widget>[
                      IconButton(
                        tooltip: 'Back',
                        onPressed: () => Navigator.of(context).maybePop(),
                        style: IconButton.styleFrom(
                          backgroundColor: AppColors.cardSurface,
                          foregroundColor: AppColors.deepPlum,
                          fixedSize: const Size(44, 44),
                          padding: EdgeInsets.zero,
                        ),
                        icon: const Icon(Icons.chevron_left_rounded, size: 26),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              heading,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTypography.screenTitle(),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Owli AI Study Companion',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTypography.screenSubtitle(),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      const OwliMascotBadge.header(),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 2, 20, 12),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 720),
                      child: Container(
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(24),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.20),
                          ),
                        ),
                        child: TabBar(
                          dividerColor: Colors.transparent,
                          indicatorSize: TabBarIndicatorSize.tab,
                          indicator: BoxDecoration(
                            color: AppColors.cardSurface,
                            borderRadius: BorderRadius.circular(20),
                            boxShadow: <BoxShadow>[
                              BoxShadow(
                                color: AppColors.cosmicGradientBottom
                                    .withValues(alpha: 0.20),
                                blurRadius: 10,
                                offset: const Offset(0, 3),
                              ),
                            ],
                          ),
                          labelColor: AppColors.cosmicViolet,
                          unselectedLabelColor: Colors.white,
                          labelStyle: AppTypography.label(
                            color: AppColors.cosmicViolet,
                          ).copyWith(fontWeight: FontWeight.w800),
                          unselectedLabelStyle: AppTypography.label(
                            color: Colors.white,
                          ),
                          tabs: const <Widget>[
                            Tab(
                              height: 44,
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: <Widget>[
                                  Icon(Icons.summarize_outlined, size: 18),
                                  SizedBox(width: 6),
                                  Flexible(
                                    child: Text(
                                      'Summary',
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Tab(
                              height: 44,
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: <Widget>[
                                  Icon(Icons.quiz_outlined, size: 18),
                                  SizedBox(width: 6),
                                  Flexible(
                                    child: Text(
                                      'Quiz',
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Tab(
                              height: 44,
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: <Widget>[
                                  Icon(
                                    Icons.psychology_alt_outlined,
                                    size: 18,
                                  ),
                                  SizedBox(width: 6),
                                  Flexible(
                                    child: Text(
                                      'Reviewer',
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: TabBarView(
                    children: <Widget>[
                      _SummaryTab(note: note, service: service),
                      _QuizTab(note: note, service: service),
                      _ReviewerTab(note: note, service: service),
                    ],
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

class _SummaryTab extends StatefulWidget {
  const _SummaryTab({required this.note, required this.service});

  final NoteItem note;
  final AiStudyService service;

  @override
  State<_SummaryTab> createState() => _SummaryTabState();
}

class _SummaryTabState extends State<_SummaryTab> {
  AiStudySummary? _summary;
  bool _loading = false;
  String? _error;

  Future<void> _summarize() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final AiStudySummary result = await widget.service.summarize(
        noteTitle: widget.note.title,
        noteBody: widget.note.body,
      );
      if (mounted) setState(() => _summary = result);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error =
              'Could not summarize this note. Check your connection and try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => _ToolPage(
    children: <Widget>[
      const CosmicEntrance(
        index: 0,
        child: _IntroCard(
          icon: Icons.summarize_outlined,
          tone: CosmicBadgeTone.violet,
          title: 'Study summary',
          description: 'Turn your note into a concise review of its key ideas.',
        ),
      ),
      CosmicEntrance(
        index: 1,
        child: FilledButton.icon(
          key: const ValueKey('ai_study_summarize'),
          onPressed: _loading ? null : _summarize,
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.cardSurface,
            foregroundColor: AppColors.cosmicViolet,
            disabledBackgroundColor: AppColors.cardSurface.withValues(
              alpha: 0.55,
            ),
            disabledForegroundColor: AppColors.mutedPlum,
            minimumSize: const Size(double.infinity, 54),
          ),
          icon: _loading
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.2,
                    color: AppColors.cosmicViolet,
                  ),
                )
              : const Icon(
                  Icons.auto_awesome_rounded,
                  color: AppColors.warmGold,
                ),
          label: Text(
            _loading ? 'Summarizing…' : 'Create summary',
            style: AppTypography.cardTitle(color: AppColors.cosmicViolet),
          ),
        ),
      ),
      if (_error != null) _InlineMessage(text: _error!, isError: true),
      if (_summary case final AiStudySummary summary) ...<Widget>[
        if (summary.usedLocalFallback) const _FallbackNotice(),
        _ResultCard(
          title: 'Key ideas',
          accentColor: AppColors.cosmicViolet,
          child: SelectableText(
            summary.text,
            style: AppTypography.body(),
          ),
        ),
      ],
      const _PrivacyNote(),
    ],
  );
}

class _QuizTab extends StatefulWidget {
  const _QuizTab({required this.note, required this.service});

  final NoteItem note;
  final AiStudyService service;

  @override
  State<_QuizTab> createState() => _QuizTabState();
}

class _QuizTabState extends State<_QuizTab> {
  List<AiQuizQuestion> _questions = const <AiQuizQuestion>[];
  int _index = 0;
  int _score = 0;
  int? _selection;
  bool _loading = false;
  bool _checked = false;
  String? _error;
  int _questionCount = 5;
  static const List<int> _questionCountOptions = <int>[5, 10, 15, 20, 25, 30];

  AiQuizQuestion? get _current =>
      _questions.isEmpty ? null : _questions[_index];

  Future<void> _startQuiz() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
      _questions = const <AiQuizQuestion>[];
      _index = 0;
      _score = 0;
      _selection = null;
      _checked = false;
    });
    try {
      final List<AiQuizQuestion> questions = await widget.service.generateQuiz(
        noteTitle: widget.note.title,
        noteBody: widget.note.body,
        questionCount: _questionCount,
      );
      if (mounted) setState(() => _questions = questions);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error =
              'Could not create a quiz from this note. Check your connection and try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _checkAnswer() {
    final AiQuizQuestion? question = _current;
    if (question == null || _selection == null || _checked) return;
    setState(() {
      _checked = true;
      if (_selection == question.correctAnswerIndex) _score++;
    });
  }

  void _nextQuestion() {
    if (_index + 1 >= _questions.length) {
      setState(() => _questions = const <AiQuizQuestion>[]);
      return;
    }
    setState(() {
      _index++;
      _selection = null;
      _checked = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final AiQuizQuestion? question = _current;
    return _ToolPage(
      children: <Widget>[
        const CosmicEntrance(
          index: 0,
          child: _IntroCard(
            icon: Icons.quiz_outlined,
            tone: CosmicBadgeTone.amber,
            title: 'Quick quiz',
            description:
                'Check what you remember with questions based on this note.',
          ),
        ),
        if (_questions.isEmpty)
          CosmicEntrance(
            index: 1,
            child: CosmicCard(
              showBackPlate: false,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      'Number of questions',
                      style: AppTypography.label(color: AppColors.deepPlum),
                    ),
                  ),
                  DropdownButton<int>(
                    key: const ValueKey('ai_study_question_count'),
                    value: _questionCount,
                    style: AppTypography.body(color: AppColors.deepPlum),
                    onChanged: _loading
                        ? null
                        : (int? value) {
                            if (value != null) {
                              setState(() => _questionCount = value);
                            }
                          },
                    items: _questionCountOptions
                        .map(
                          (int count) => DropdownMenuItem<int>(
                            value: count,
                            child: Text('$count'),
                          ),
                        )
                        .toList(growable: false),
                  ),
                ],
              ),
            ),
          ),
        if (_questions.isEmpty)
          CosmicEntrance(
            index: 2,
            child: FilledButton.icon(
              key: const ValueKey('ai_study_start_quiz'),
              onPressed: _loading ? null : _startQuiz,
              style: FilledButton.styleFrom(
                backgroundColor: AppColors.cardSurface,
                foregroundColor: AppColors.cosmicViolet,
                disabledBackgroundColor: AppColors.cardSurface.withValues(
                  alpha: 0.55,
                ),
                minimumSize: const Size(double.infinity, 54),
              ),
              icon: _loading
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.2,
                        color: AppColors.cosmicViolet,
                      ),
                    )
                  : const Icon(
                      Icons.play_arrow_rounded,
                      color: AppColors.cosmicViolet,
                    ),
              label: Text(
                _loading ? 'Preparing questions…' : 'Start quiz',
                style: AppTypography.cardTitle(color: AppColors.cosmicViolet),
              ),
            ),
          ),
        if (_error != null) _InlineMessage(text: _error!, isError: true),
        if (question != null) ...<Widget>[
          if (question.usedLocalFallback) const _FallbackNotice(),
          Align(
            alignment: Alignment.centerLeft,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.24),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  const Icon(
                    Icons.stars_rounded,
                    color: AppColors.warmGold,
                    size: 16,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    'Question ${_index + 1} of ${_questions.length} · Score $_score',
                    style: AppTypography.label(color: Colors.white),
                  ),
                ],
              ),
            ),
          ),
          _ResultCard(
            title: question.topic,
            accentColor: AppColors.cosmicVioletLight,
            child: Text(
              question.question,
              style: AppTypography.sectionTitle(color: AppColors.deepPlum)
                  .copyWith(fontSize: 16.5, height: 1.35),
            ),
          ),
          for (int i = 0; i < question.options.length; i++)
            _QuizOption(
              label: question.options[i],
              selected: _selection == i,
              enabled: !_checked,
              correct: _checked && i == question.correctAnswerIndex,
              incorrect:
                  _checked &&
                  _selection == i &&
                  i != question.correctAnswerIndex,
              onTap: () => setState(() => _selection = i),
            ),
          if (_checked)
            _InlineMessage(
              text:
                  '${_selection == question.correctAnswerIndex ? 'Correct. ' : 'Review this one. '}${question.explanation}',
              isError: _selection != question.correctAnswerIndex,
            ),
          FilledButton(
            onPressed: _checked
                ? _nextQuestion
                : _selection == null
                ? null
                : _checkAnswer,
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.cardSurface,
              foregroundColor: AppColors.cosmicViolet,
              disabledBackgroundColor: Colors.white.withValues(alpha: 0.26),
              disabledForegroundColor: Colors.white.withValues(alpha: 0.72),
              minimumSize: const Size(double.infinity, 54),
            ),
            child: Text(
              _checked
                  ? (_index + 1 == _questions.length
                        ? 'Finish quiz'
                        : 'Next question')
                  : 'Check answer',
              style: AppTypography.cardTitle(
                color: (_checked || _selection != null)
                    ? AppColors.cosmicViolet
                    : Colors.white.withValues(alpha: 0.75),
              ),
            ),
          ),
          const _PrivacyNote(),
        ],
      ],
    );
  }
}

class _ReviewerTab extends StatefulWidget {
  const _ReviewerTab({required this.note, required this.service});

  final NoteItem note;
  final AiStudyService service;

  @override
  State<_ReviewerTab> createState() => _ReviewerTabState();
}

class _ReviewerTabState extends State<_ReviewerTab> {
  final TextEditingController _answerController = TextEditingController();
  AiQuizQuestion? _prompt;
  AiReviewFeedback? _feedback;
  bool _loading = false;
  String? _error;
  final Set<String> _weakAreas = <String>{};

  Future<void> _nextPrompt() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
      _feedback = null;
      _answerController.clear();
    });
    try {
      final List<AiQuizQuestion> questions = await widget.service.generateQuiz(
        noteTitle: widget.note.title,
        noteBody: widget.note.body,
        questionCount: 1,
      );
      if (mounted) setState(() => _prompt = questions.first);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error =
              'Could not prepare a reviewer prompt. Check your connection and try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _evaluate() async {
    final AiQuizQuestion? prompt = _prompt;
    final String answer = _answerController.text.trim();
    if (prompt == null || answer.isEmpty || _loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final AiReviewFeedback result = await widget.service.evaluateAnswer(
        noteTitle: widget.note.title,
        noteBody: widget.note.body,
        question: prompt.question,
        expectedAnswer: prompt.correctAnswer,
        userAnswer: answer,
      );
      if (!mounted) return;
      setState(() {
        _feedback = result;
        if (!result.isCorrect && result.weakArea.isNotEmpty) {
          _weakAreas.add(result.weakArea);
        }
      });
    } catch (_) {
      if (mounted) {
        setState(
          () => _error =
              'Could not review this answer. Check your connection and try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  void dispose() {
    _answerController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bool canReview =
        _feedback == null &&
        _answerController.text.trim().isNotEmpty &&
        !_loading;
    return _ToolPage(
      children: <Widget>[
        const CosmicEntrance(
          index: 0,
          child: _IntroCard(
            icon: Icons.psychology_alt_outlined,
            tone: CosmicBadgeTone.aqua,
            title: 'Active recall reviewer',
            description:
                'Answer in your own words. Owli will check the key ideas and help you spot what to revisit.',
          ),
        ),
        CosmicEntrance(
          index: 1,
          child: FilledButton.icon(
            key: const ValueKey('ai_study_reviewer_start'),
            onPressed: _loading ? null : _nextPrompt,
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.cardSurface,
              foregroundColor: AppColors.cosmicViolet,
              disabledBackgroundColor: AppColors.cardSurface.withValues(
                alpha: 0.55,
              ),
              minimumSize: const Size(double.infinity, 54),
            ),
            icon: _loading
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      color: AppColors.cosmicViolet,
                    ),
                  )
                : Icon(
                    _prompt == null
                        ? Icons.play_arrow_rounded
                        : Icons.skip_next_rounded,
                    color: AppColors.cosmicViolet,
                  ),
            label: Text(
              _loading
                  ? 'Preparing…'
                  : _prompt == null
                  ? 'Start reviewer'
                  : 'Next question',
              style: AppTypography.cardTitle(color: AppColors.cosmicViolet),
            ),
          ),
        ),
        if (_error != null) _InlineMessage(text: _error!, isError: true),
        if (_prompt case final AiQuizQuestion prompt) ...<Widget>[
          if (prompt.usedLocalFallback) const _FallbackNotice(),
          _ResultCard(
            title: prompt.topic,
            accentColor: AppColors.cosmicVioletLight,
            child: Text(
              'Explain in your own words: ${prompt.question}',
              style: AppTypography.sectionTitle(color: AppColors.deepPlum)
                  .copyWith(fontSize: 16.5, height: 1.35),
            ),
          ),
          CosmicCard(
            showBackPlate: false,
            padding: const EdgeInsets.all(16),
            child: TextField(
              key: const ValueKey('ai_study_reviewer_answer'),
              controller: _answerController,
              minLines: 3,
              maxLines: 6,
              enabled: _feedback == null && !_loading,
              onChanged: (_) => setState(() {}),
              style: AppTypography.body(),
              decoration: const InputDecoration(
                labelText: 'Your answer',
                hintText: 'Write what you remember…',
                alignLabelWithHint: true,
              ),
            ),
          ),
          FilledButton.icon(
            onPressed: canReview ? _evaluate : null,
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.primaryPurple,
              foregroundColor: Colors.white,
              disabledBackgroundColor: Colors.white.withValues(alpha: 0.22),
              disabledForegroundColor: Colors.white.withValues(alpha: 0.65),
              minimumSize: const Size(double.infinity, 54),
            ),
            icon: _loading
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.check_circle_outline),
            label: Text(
              _loading ? 'Reviewing…' : 'Review my answer',
              style: AppTypography.cardTitle(
                color: canReview
                    ? Colors.white
                    : Colors.white.withValues(alpha: 0.72),
              ),
            ),
          ),
          if (_feedback case final AiReviewFeedback feedback) ...<Widget>[
            if (feedback.usedLocalFallback) const _FallbackNotice(),
            _InlineMessage(
              text: feedback.feedback,
              isError: !feedback.isCorrect,
            ),
            if (_weakAreas.isNotEmpty)
              _ResultCard(
                title: 'Topics to revisit',
                accentColor: AppColors.warmGold,
                child: Text(
                  _weakAreas.join('\n'),
                  style: AppTypography.body(),
                ),
              ),
          ],
          const _PrivacyNote(),
        ],
      ],
    );
  }
}

class _ToolPage extends StatelessWidget {
  const _ToolPage({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 720),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
        children: <Widget>[
          for (int i = 0; i < children.length; i++) ...<Widget>[
            if (i > 0) const SizedBox(height: 14),
            children[i],
          ],
        ],
      ),
    ),
  );
}

class _IntroCard extends StatelessWidget {
  const _IntroCard({
    required this.icon,
    required this.tone,
    required this.title,
    required this.description,
  });

  final IconData icon;
  final CosmicBadgeTone tone;
  final String title;
  final String description;

  @override
  Widget build(BuildContext context) => CosmicCard(
    showBackPlate: true,
    padding: const EdgeInsets.all(18),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        CosmicIconBadge(
          icon: icon,
          tone: tone,
          size: 50,
          iconSize: 24,
          borderRadius: BorderRadius.circular(16),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(title, style: AppTypography.sectionTitle()),
              const SizedBox(height: 5),
              Text(description, style: AppTypography.bodyMuted()),
            ],
          ),
        ),
      ],
    ),
  );
}

class _ResultCard extends StatelessWidget {
  const _ResultCard({
    required this.title,
    required this.child,
    this.accentColor = AppColors.cosmicViolet,
  });

  final String title;
  final Widget child;
  final Color accentColor;

  @override
  Widget build(BuildContext context) => CosmicCard(
    showBackPlate: false,
    padding: const EdgeInsets.all(20),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: accentColor.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(999),
          ),
          child: Text(
            title,
            style: AppTypography.label(color: accentColor),
          ),
        ),
        const SizedBox(height: 12),
        child,
      ],
    ),
  );
}

class _QuizOption extends StatelessWidget {
  const _QuizOption({
    required this.label,
    required this.selected,
    required this.enabled,
    required this.correct,
    required this.incorrect,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool enabled;
  final bool correct;
  final bool incorrect;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final Color background = correct
        ? const Color(0xFFEAFBF4)
        : incorrect
        ? const Color(0xFFFDEEEF)
        : selected
        ? AppColors.softLavender
        : AppColors.cardSurface;
    final Color border = correct
        ? AppColors.positiveMint
        : incorrect
        ? AppColors.destructiveRed
        : selected
        ? AppColors.cosmicViolet
        : AppColors.lavenderBorder;
    return Semantics(
      button: true,
      selected: selected,
      enabled: enabled,
      child: Material(
        color: background,
        borderRadius: BorderRadius.circular(20),
        elevation: 0,
        child: InkWell(
          onTap: enabled ? onTap : null,
          borderRadius: BorderRadius.circular(20),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: border,
                width: (selected || correct || incorrect) ? 1.8 : 1.2,
              ),
            ),
            child: Row(
              children: <Widget>[
                Icon(
                  correct
                      ? Icons.check_circle_rounded
                      : incorrect
                      ? Icons.cancel_rounded
                      : selected
                      ? Icons.radio_button_checked_rounded
                      : Icons.radio_button_unchecked_rounded,
                  color: border,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    label,
                    style: AppTypography.body(color: AppColors.deepPlum)
                        .copyWith(
                          fontWeight: selected
                              ? FontWeight.w700
                              : FontWeight.w500,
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

class _FallbackNotice extends StatelessWidget {
  const _FallbackNotice();

  @override
  Widget build(BuildContext context) => const _InlineMessage(
    text: 'AI is unavailable, so this result uses a basic offline fallback.',
    isError: false,
  );
}

class _PrivacyNote extends StatelessWidget {
  const _PrivacyNote();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Icon(
          Icons.info_outline_rounded,
          size: 16,
          color: AppColors.moonLavender.withValues(alpha: 0.85),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            'The selected note text is sent to Firebase AI Logic when online. Review AI output before relying on it.',
            style: AppTypography.caption(
              color: AppColors.moonLavender.withValues(alpha: 0.88),
            ),
          ),
        ),
      ],
    ),
  );
}

class _InlineMessage extends StatelessWidget {
  const _InlineMessage({required this.text, required this.isError});

  final String text;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final Color fill = isError
        ? const Color(0xFFFDEEEF)
        : AppColors.cardSurface;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: isError
              ? AppColors.destructiveRed.withValues(alpha: 0.36)
              : AppColors.lavenderBorder,
          width: 1.4,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          CosmicIconBadge(
            icon: isError
                ? Icons.error_outline_rounded
                : Icons.auto_awesome_rounded,
            tone: isError ? CosmicBadgeTone.rose : CosmicBadgeTone.violet,
            size: 30,
            iconSize: 16,
            borderRadius: BorderRadius.circular(10),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: AppTypography.body(
                color: isError ? AppColors.destructiveRed : AppColors.deepPlum,
              ).copyWith(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }
}
