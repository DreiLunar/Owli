import 'package:flutter/widgets.dart';

import '../../domain/services/ai_study_service.dart';

/// Lightweight offline support for OW-041. Results are deliberately marked so
/// the interface can distinguish them from model-generated study guidance.
class LocalAiStudyService implements AiStudyService {
  const LocalAiStudyService({this.simulatedDelay});

  final Duration? simulatedDelay;

  static bool get _isFlutterTestBinding =>
      WidgetsBinding.instance.runtimeType.toString().contains(
        'TestWidgetsFlutterBinding',
      );

  Future<void> _wait() async {
    final Duration delay = simulatedDelay ??
        (_isFlutterTestBinding
            ? Duration.zero
            : const Duration(milliseconds: 250));
    if (delay > Duration.zero) await Future<void>.delayed(delay);
  }

  List<String> _sentences(String text) => text
      .replaceAll('\r\n', '\n')
      .split(RegExp(r'(?<=[.!?])\s+|\n+|;\s+'))
      .map((String part) => part.trim())
      .where((String part) => part.length >= 12)
      .toSet()
      .toList(growable: false);

  @override
  Future<AiStudySummary> summarize({
    required String noteTitle,
    required String noteBody,
  }) async {
    await _wait();
    final List<String> sentences = _sentences(noteBody);
    if (sentences.isEmpty) {
      throw const AiStudyException('Add a few complete sentences to this note.');
    }
    final String summary = sentences.take(3).join(' ');
    return AiStudySummary(
      text: summary.length > 900 ? '${summary.substring(0, 897)}…' : summary,
      usedLocalFallback: true,
    );
  }

  @override
  Future<List<AiQuizQuestion>> generateQuiz({
    required String noteTitle,
    required String noteBody,
    int questionCount = 5,
  }) async {
    await _wait();
    if (questionCount < 1 || questionCount > 30) {
      throw const AiStudyException('Choose between 1 and 30 quiz questions.');
    }
    final List<String> sentences = _sentences(noteBody);
    if (sentences.isEmpty) {
      throw const AiStudyException('Add a few complete sentences to this note.');
    }

    final List<AiQuizQuestion> questions = <AiQuizQuestion>[];
    for (int i = 0; i < sentences.length && questions.length < questionCount; i++) {
      final String answer = sentences[i];
      final List<String> options = <String>[answer];
      for (int offset = 1; offset < sentences.length && options.length < 4; offset++) {
        final String candidate = sentences[(i + offset) % sentences.length];
        if (!options.contains(candidate)) options.add(candidate);
      }
      int filler = 1;
      while (options.length < 4) {
        final String option = 'This detail is not stated in the note ($filler).';
        if (!options.contains(option)) options.add(option);
        filler++;
      }
      questions.add(
        AiQuizQuestion(
          question: 'Which statement is supported by "${noteTitle.trim().isEmpty ? 'this note' : noteTitle.trim()}"?',
          options: List<String>.unmodifiable(options),
          correctAnswerIndex: 0,
          explanation: 'This sentence comes directly from your note.',
          topic: noteTitle.trim().isEmpty ? 'Note review' : noteTitle.trim(),
          usedLocalFallback: true,
        ),
      );
    }
    return List<AiQuizQuestion>.unmodifiable(questions);
  }

  @override
  Future<AiReviewFeedback> evaluateAnswer({
    required String noteTitle,
    required String noteBody,
    required String question,
    required String expectedAnswer,
    required String userAnswer,
  }) async {
    await _wait();
    final Set<String> expected = _keywords(expectedAnswer);
    final Set<String> submitted = _keywords(userAnswer);
    final int overlap = expected.intersection(submitted).length;
    final double coverage = expected.isEmpty ? 0 : overlap / expected.length;
    final bool correct = coverage >= 0.45 || _normalize(userAnswer).contains(
      _normalize(expectedAnswer),
    );
    return AiReviewFeedback(
      isCorrect: correct,
      feedback: correct
          ? 'Your answer includes the main ideas found in the expected answer.'
          : 'Your answer is missing some key ideas. Compare it with the note and try again.',
      weakArea: correct ? '' : noteTitle.trim().isEmpty ? 'Review this note' : noteTitle.trim(),
      usedLocalFallback: true,
    );
  }

  Set<String> _keywords(String text) => _normalize(text)
      .split(' ')
      .where((String word) => word.length > 3)
      .toSet();

  String _normalize(String text) => text
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9 ]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}
