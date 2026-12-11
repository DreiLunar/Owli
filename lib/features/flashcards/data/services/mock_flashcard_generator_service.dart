import 'package:flutter/widgets.dart';

import '../../domain/services/flashcard_generator_service.dart';

/// Deterministic offline flashcard generator used for local runs and tests.
///
/// Extracts key concepts, definitions, and sentences from a note's title and
/// body into crisp Q&A [GeneratedFlashcardDraft] pairs scaled to the source
/// note's length and requested card count, with zero network dependencies.
class MockFlashcardGeneratorService implements FlashcardGeneratorService {
  const MockFlashcardGeneratorService({this.simulatedDelay});

  /// Optional delay before returning generated drafts.
  ///
  /// Defaults to [Duration.zero] inside Flutter widget tests so
  /// `pumpAndSettle()` completes immediately, and `650ms` in live app runs.
  final Duration? simulatedDelay;

  static bool get _isFlutterTestBinding => WidgetsBinding.instance.runtimeType
      .toString()
      .contains('TestWidgetsFlutterBinding');

  Duration get _effectiveDelay =>
      simulatedDelay ??
      (_isFlutterTestBinding
          ? Duration.zero
          : const Duration(milliseconds: 650));

  @override
  Future<List<GeneratedFlashcardDraft>> generateFromNote({
    required String noteTitle,
    required String noteBody,
    String? noteId,
    int? maxCards,
  }) async {
    final Duration delay = _effectiveDelay;
    if (delay > Duration.zero) {
      await Future<void>.delayed(delay);
    }

    final int limit =
        (maxCards ?? FlashcardGeneratorService.defaultAutoMaxCards).clamp(
          1,
          FlashcardGeneratorService.maxAllowedCards,
        );
    final String cleanTitle = noteTitle.trim().isEmpty
        ? 'Study Note'
        : noteTitle.trim();
    final String cleanBody = noteBody.trim();

    if (cleanBody.isEmpty) {
      throw StateError('Note body is empty. Add some notes before generating.');
    }

    final List<String> segments = _extractSegments(cleanBody);
    final List<GeneratedFlashcardDraft> drafts = <GeneratedFlashcardDraft>[];
    final Set<String> seenFronts = <String>{};

    void addDraft(String front, String back) {
      if (drafts.length >= limit) return;
      final String trimmedFront = front.trim();
      final String trimmedBack = back.trim();
      if (trimmedFront.isEmpty || trimmedBack.isEmpty) return;
      final String key = trimmedFront.toLowerCase();
      if (seenFronts.add(key)) {
        drafts.add(
          GeneratedFlashcardDraft(front: trimmedFront, back: trimmedBack),
        );
      }
    }

    for (final String segment in segments) {
      if (drafts.length >= limit) break;
      final GeneratedFlashcardDraft? parsed = _draftFromSegment(
        cleanTitle,
        segment,
      );
      if (parsed != null) {
        addDraft(parsed.front, parsed.back);
      }
    }

    // Extract additional keyword-grounded cards when an explicit count was
    // requested or to ensure at least 3 helpful study cards for brief notes.
    final int targetMin = limit < 3 ? limit : 3;
    final int keywordGoal = maxCards != null ? limit : targetMin;
    if (drafts.length < keywordGoal) {
      final List<String> keywords = _extractKeywords(cleanTitle, cleanBody);
      for (final String keyword in keywords) {
        if (drafts.length >= keywordGoal) break;
        addDraft(
          'How does "$keyword" relate to $cleanTitle?',
          _sentenceContaining(segments, keyword) ?? cleanBody,
        );
      }
    }

    if (drafts.length < targetMin) {
      addDraft('What is the core takeaway of $cleanTitle?', cleanBody);
    }

    if (drafts.length < targetMin) {
      addDraft('Summarize $cleanTitle in your own words.', segments.first);
    }

    if (drafts.length < targetMin) {
      addDraft(
        'How would you explain $cleanTitle during an exam?',
        'Key point: ${segments.first}',
      );
    }

    return List<GeneratedFlashcardDraft>.unmodifiable(drafts.take(limit));
  }

  List<String> _extractSegments(String body) {
    final List<String> rawParts = body
        .replaceAll('\r\n', '\n')
        .split(RegExp(r'(?<=[.!?])\s+|\n+|;\s+'));

    final List<String> cleaned = <String>[];
    for (final String part in rawParts) {
      final String normalized = part
          .replaceFirst(RegExp(r'^[\-\*\u2022\d\.\)\s]+'), '')
          .trim();
      if (normalized.length >= 12) {
        cleaned.add(normalized);
      }
    }

    if (cleaned.isEmpty) {
      cleaned.add(body);
    }
    return cleaned;
  }

  GeneratedFlashcardDraft? _draftFromSegment(String title, String segment) {
    // Pattern 1: "Concept: explanation"
    final int colonIndex = segment.indexOf(':');
    if (colonIndex > 2 && colonIndex < segment.length - 6) {
      final String term = segment.substring(0, colonIndex).trim();
      final String definition = segment.substring(colonIndex + 1).trim();
      if (term.split(RegExp(r'\s+')).length <= 7 && definition.length >= 8) {
        final bool plural =
            term.contains(',') || term.toLowerCase().endsWith('s');
        return GeneratedFlashcardDraft(
          front: plural
              ? 'What are $term in $title?'
              : 'What is $term in $title?',
          back: _capitalize(definition),
        );
      }
    }

    // Pattern 2: "<Subject> <action verb> <predicate>"
    final RegExpMatch? verbMatch = RegExp(
      r'^([A-Za-z0-9\-\s]{2,42}?)\s+'
      r'(is|are|means|refers to|allows|reads|uses|moves|defines|describes|consists of|represents)\s+'
      r'(.+)$',
      caseSensitive: false,
    ).firstMatch(segment);

    if (verbMatch != null) {
      final String subject = verbMatch.group(1)!.trim();
      final String verb = verbMatch.group(2)!.toLowerCase();
      final String question = switch (verb) {
        'is' || 'means' || 'refers to' || 'defines' => 'What is $subject?',
        'are' => 'What are $subject?',
        'allows' => 'What do $subject allow?',
        'reads' || 'uses' || 'moves' => 'How does $subject work?',
        _ => 'How is $subject described in $title?',
      };
      return GeneratedFlashcardDraft(
        front: question,
        back: _capitalize(segment),
      );
    }

    // Pattern 3: General concept sentence.
    final List<String> keywords = _extractKeywords(title, segment);
    if (keywords.isNotEmpty) {
      return GeneratedFlashcardDraft(
        front: 'What does $title explain about ${keywords.first}?',
        back: _capitalize(segment),
      );
    }

    return GeneratedFlashcardDraft(
      front: 'Explain this key concept from $title.',
      back: _capitalize(segment),
    );
  }

  List<String> _extractKeywords(String title, String text) {
    const Set<String> stopWords = <String>{
      'about',
      'after',
      'allow',
      'allows',
      'also',
      'and',
      'basics',
      'between',
      'can',
      'from',
      'have',
      'into',
      'introduction',
      'more',
      'move',
      'moves',
      'note',
      'notes',
      'reads',
      'several',
      'solving',
      'study',
      'that',
      'their',
      'them',
      'there',
      'these',
      'this',
      'time',
      'using',
      'when',
      'with',
      'without',
    };

    final Set<String> titleWords = title
        .toLowerCase()
        .split(RegExp(r'[^a-z0-9]+'))
        .where((String w) => w.isNotEmpty)
        .toSet();

    final List<String> candidates = <String>[];
    final Set<String> seen = <String>{};

    for (final RegExpMatch match in RegExp(
      r'[A-Za-z][A-Za-z0-9\-]{3,}',
    ).allMatches(text)) {
      final String word = match.group(0)!;
      final String lower = word.toLowerCase();
      if (stopWords.contains(lower) || titleWords.contains(lower)) continue;
      if (seen.add(lower)) {
        candidates.add(word);
      }
    }
    return candidates;
  }

  String? _sentenceContaining(List<String> segments, String keyword) {
    final String lower = keyword.toLowerCase();
    for (final String segment in segments) {
      if (segment.toLowerCase().contains(lower)) {
        return _capitalize(segment);
      }
    }
    return null;
  }

  String _capitalize(String text) {
    if (text.isEmpty) return text;
    return text[0].toUpperCase() + text.substring(1);
  }
}
