/// Editable flashcard draft produced by Owli AI from a saved study note.
class GeneratedFlashcardDraft {
  const GeneratedFlashcardDraft({required this.front, required this.back});

  final String front;
  final String back;

  GeneratedFlashcardDraft copyWith({String? front, String? back}) {
    return GeneratedFlashcardDraft(
      front: front ?? this.front,
      back: back ?? this.back,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is GeneratedFlashcardDraft &&
        other.front == front &&
        other.back == back;
  }

  @override
  int get hashCode => Object.hash(front, back);
}

/// A generation request rejected before contacting the AI provider.
class FlashcardGenerationException implements Exception {
  const FlashcardGenerationException({
    required this.code,
    required this.message,
  });

  final String code;
  final String message;

  @override
  String toString() => message;
}

/// Generates study flashcard Q&A drafts from a note's title and body.
abstract class FlashcardGeneratorService {
  /// Default upper bound when [maxCards] is `null` ("Auto (All Key Concepts)").
  static const int defaultAutoMaxCards = 25;

  /// Hard safety ceiling supported for explicit or automatic generation.
  static const int maxAllowedCards = 30;

  /// Preset card counts offered in the UI (`null` = Auto / all key concepts).
  static const List<int?> cardCountOptions = <int?>[null, 5, 10, 15, 20];

  /// Generates flashcard drafts from [noteTitle] and [noteBody].
  ///
  /// When [maxCards] is `null`, the generator dynamically scales the card count
  /// to cover all distinct key concepts in the note (up to
  /// [defaultAutoMaxCards]). When provided, [maxCards] must be between `1` and
  /// [maxAllowedCards].
  Future<List<GeneratedFlashcardDraft>> generateFromNote({
    required String noteTitle,
    required String noteBody,
    String? noteId,
    int? maxCards,
  });
}
