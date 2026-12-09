import 'package:material_ui/material_ui.dart';

import '../../features/auth/data/auth_repository.dart';
import '../../features/flashcards/data/repositories/firebase_study_repository.dart';
import '../../features/flashcards/data/services/fallback_ai_study_service.dart';
import '../../features/flashcards/data/services/fallback_flashcard_generator_service.dart';
import '../../features/flashcards/data/services/firebase_ai_study_service.dart';
import '../../features/flashcards/data/services/firebase_flashcard_generator_service.dart';
import '../../features/flashcards/data/services/local_ai_study_service.dart';
import '../../features/flashcards/data/services/mock_flashcard_generator_service.dart';
import '../../features/notes/data/notes_repository.dart';

import 'app_shell.dart';

class AuthenticatedAppShell extends StatefulWidget {
  const AuthenticatedAppShell({super.key});

  @override
  State<AuthenticatedAppShell> createState() => _AuthenticatedAppShellState();
}

class _AuthenticatedAppShellState extends State<AuthenticatedAppShell> {
  late final FirebaseStudyRepository _studyRepository;
  late final FallbackFlashcardGeneratorService _flashcardGeneratorService;
  late final FallbackAiStudyService _aiStudyService;
  late final NotesRepository _notesRepository;
  late final Stream<String?> _displayNameStream;

  @override
  void initState() {
    super.initState();

    _studyRepository = FirebaseStudyRepository();
    _flashcardGeneratorService = FallbackFlashcardGeneratorService(
      remote: FirebaseFlashcardGeneratorService(),
      local: const MockFlashcardGeneratorService(),
    );
    _aiStudyService = FallbackAiStudyService(
      remote: FirebaseAiStudyService(),
      local: const LocalAiStudyService(),
    );
    _notesRepository = NotesRepository();
    _displayNameStream = AuthRepository().displayNameChanges();
  }

  Future<void> _signOut() async {
    await AuthRepository().signOut();
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<String?>(
      stream: _displayNameStream,
      builder: (context, snapshot) => AppShell(
        studyRepository: _studyRepository,
        studySubjectId: 'general',
        notesRepository: _notesRepository,
        flashcardGeneratorService: _flashcardGeneratorService,
        aiStudyService: _aiStudyService,
        profileName: snapshot.data,
        onSignOut: _signOut,
      ),
    );
  }
}
