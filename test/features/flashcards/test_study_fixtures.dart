import 'package:owli/features/flashcards/data/mock/mock_study_store.dart';
import 'package:owli/features/flashcards/data/repositories/mock_study_repository.dart';
import 'package:owli/features/flashcards/domain/models/deck.dart';
import 'package:owli/features/flashcards/domain/models/flashcard.dart';

final DateTime _fixtureDate = DateTime(2026, 11, 24);

List<Deck> buildTestDecks({String ownerId = 'mock_user'}) => <Deck>[
  Deck(
    id: 'deck_001',
    ownerId: ownerId,
    title: 'Automata Theory',
    description: 'Finite automata and formal languages',
    createdAt: _fixtureDate,
    updatedAt: _fixtureDate,
  ),
  Deck(
    id: 'deck_002',
    ownerId: ownerId,
    title: 'Mobile Computing',
    description: 'Mobile networks and architectures',
    createdAt: _fixtureDate,
    updatedAt: _fixtureDate,
  ),
  Deck(
    id: 'deck_003',
    ownerId: ownerId,
    title: 'Data Analysis',
    description: 'Statistics and data interpretation',
    createdAt: _fixtureDate,
    updatedAt: _fixtureDate,
  ),
];

List<Flashcard> buildTestFlashcards() => <Flashcard>[
  Flashcard(
    id: 'card_001',
    deckId: 'deck_001',
    front: 'What is a DFA?',
    back: 'A deterministic finite automaton.',
    createdAt: _fixtureDate,
    updatedAt: _fixtureDate,
  ),
  Flashcard(
    id: 'card_002',
    deckId: 'deck_001',
    front: 'What is an alphabet?',
    back: 'A finite set of symbols.',
    createdAt: _fixtureDate,
    updatedAt: _fixtureDate,
  ),
  Flashcard(
    id: 'card_003',
    deckId: 'deck_002',
    front: 'What is mobile computing?',
    back: 'Computing using portable devices.',
    createdAt: _fixtureDate,
    updatedAt: _fixtureDate,
  ),
  Flashcard(
    id: 'card_004',
    deckId: 'deck_002',
    front: 'What is LAN?',
    back: 'Local Area Network.',
    createdAt: _fixtureDate,
    updatedAt: _fixtureDate,
  ),
  Flashcard(
    id: 'card_005',
    deckId: 'deck_003',
    front: 'What is the mean?',
    back: 'The sum of values divided by their count.',
    createdAt: _fixtureDate,
    updatedAt: _fixtureDate,
  ),
  Flashcard(
    id: 'card_006',
    deckId: 'deck_003',
    front: 'What is the median?',
    back:
        'The middle value of an ordered dataset, '
        'or the mean of the two middle values.',
    createdAt: _fixtureDate,
    updatedAt: _fixtureDate,
  ),
];

MockStudyStore createTestStudyStore({String ownerId = 'mock_user'}) {
  return MockStudyStore(
    initialDecks: buildTestDecks(ownerId: ownerId),
    initialFlashcards: buildTestFlashcards(),
  );
}

MockStudyRepository createTestStudyRepository({String userId = 'mock_user'}) {
  return MockStudyRepository(
    store: createTestStudyStore(ownerId: userId),
    userId: userId,
  );
}
