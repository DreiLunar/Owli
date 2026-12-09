import 'package:flutter/foundation.dart';

import '../../domain/services/flashcard_generator_service.dart';

/// Uses Firebase AI Logic first and falls back to the local generator for
/// connectivity, provider, quota, or response-format failures.
class FallbackFlashcardGeneratorService implements FlashcardGeneratorService {
  const FallbackFlashcardGeneratorService({
    required this._remote,
    required this._local,
  });

  final FlashcardGeneratorService _remote;
  final FlashcardGeneratorService _local;

  @override
  Future<List<GeneratedFlashcardDraft>> generateFromNote({
    required String noteTitle,
    required String noteBody,
    String? noteId,
    int maxCards = 6,
  }) async {
    try {
      return await _remote.generateFromNote(
        noteTitle: noteTitle,
        noteBody: noteBody,
        noteId: noteId,
        maxCards: maxCards,
      );
    } on FlashcardGenerationException {
      rethrow;
    } catch (error, stackTrace) {
      debugPrint(
        'Firebase AI Logic flashcard generation failed '
        '(${error.runtimeType}): $error\n$stackTrace; using local fallback.',
      );
    }

    return _local.generateFromNote(
      noteTitle: noteTitle,
      noteBody: noteBody,
      noteId: noteId,
      maxCards: maxCards,
    );
  }
}