import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:owli/core/theme/app_theme.dart';
import 'package:owli/features/account/presentation/screens/account_screen.dart';
import 'package:owli/features/account/presentation/screens/edit_profile_screen.dart';
import 'package:owli/features/account/presentation/widgets/profile_detail_modal.dart';
import 'package:owli/features/auth/presentation/sign_in_screen.dart';
import 'package:owli/features/home/presentation/screens/home_screen.dart';

void main() {
  group('Cosmic SignInScreen', () {
    testWidgets(
      'switches between Sign in and Create account modes and toggles password',
      (WidgetTester tester) async {
        String? signedInEmail;
        String? signedUpUsername;

        await tester.binding.setSurfaceSize(const Size(430, 960));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: SignInScreen(
              onSignIn: (String email, String password) async {
                signedInEmail = email;
              },
              onSignUp: (String name, String email, String password) async {
                signedUpUsername = name;
              },
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Owli'), findsOneWidget);
        expect(
          find.text('Catch a thought. Make it something wonderful.'),
          findsOneWidget,
        );
        expect(find.text('12 cards'), findsOneWidget);
        expect(find.text('70% mastered'), findsOneWidget);
        expect(find.text('Remember me'), findsOneWidget);
        expect(find.text('Forgot password?'), findsOneWidget);
        expect(find.text('Notes'), findsOneWidget);
        expect(find.text('Flashcards'), findsOneWidget);
        expect(find.text('Progress'), findsOneWidget);

        // Toggle password visibility from Show -> Hide.
        expect(find.text('Show'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('auth_password_toggle')));
        await tester.pump();
        expect(find.text('Hide'), findsOneWidget);

        // Submit sign in.
        await tester.enterText(
          find.byKey(const ValueKey('auth_email_field')),
          'student@owli.app',
        );
        await tester.enterText(
          find.byKey(const ValueKey('auth_password_field')),
          'secret123',
        );
        await tester.tap(find.byKey(const ValueKey('auth_submit_button')));
        await tester.pumpAndSettle();
        expect(signedInEmail, 'student@owli.app');

        // Switch to Create account mode.
        await tester.tap(find.byKey(const ValueKey('auth_tab_create_account')));
        await tester.pumpAndSettle();

        expect(find.text('Start your little library today.'), findsOneWidget);
        expect(find.text('New deck'), findsOneWidget);
        expect(find.text('Day 1 streak'), findsOneWidget);
        expect(find.text('Username'), findsOneWidget);
        expect(find.text('Confirm Password'), findsOneWidget);
        expect(find.text('Use 8+ characters with a number'), findsOneWidget);

        await tester.enterText(
          find.byKey(const ValueKey('auth_username_field')),
          'NightOwl',
        );
        await tester.enterText(
          find.byKey(const ValueKey('auth_email_field')),
          'owl@owli.app',
        );
        await tester.enterText(
          find.byKey(const ValueKey('auth_password_field')),
          'CosmicPass1',
        );
        await tester.enterText(
          find.byKey(const ValueKey('auth_confirm_password_field')),
          'CosmicPass1',
        );

        final Finder submitBtn = find.byKey(
          const ValueKey('auth_submit_button'),
        );
        await tester.ensureVisible(submitBtn);
        await tester.tap(submitBtn);
        await tester.pumpAndSettle();
        expect(signedUpUsername, 'NightOwl');
      },
    );
  });

  group('Cosmic HomeScreen', () {
    test('timeOfDayGreeting returns morning, afternoon, and evening', () {
      expect(timeOfDayGreeting(0), 'Good morning');
      expect(timeOfDayGreeting(11), 'Good morning');
      expect(timeOfDayGreeting(12), 'Good afternoon');
      expect(timeOfDayGreeting(17), 'Good afternoon');
      expect(timeOfDayGreeting(18), 'Good evening');
      expect(timeOfDayGreeting(23), 'Good evening');
    });

    testWidgets(
      'renders dynamic greeting, cards, mastery ring, and action callbacks',
      (WidgetTester tester) async {
        bool resumed = false;
        bool viewedNotes = false;
        DateTime currentTime = DateTime(2026, 12, 9, 9, 30);

        await tester.binding.setSurfaceSize(const Size(430, 960));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: HomeScreen(
              displayName: 'Alex',
              activeDeckTitle: 'Biology 101',
              activeDeckCardCount: 12,
              notesCount: 12,
              decksCount: 4,
              learnedCount: 28,
              totalCardsCount: 40,
              clock: () => currentTime,
              onResumeStudy: () => resumed = true,
              onViewAllNotes: () => viewedNotes = true,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Good morning,'), findsOneWidget);
        expect(find.text('Alex!'), findsOneWidget);
        expect(find.text('Keep it up!'), findsOneWidget);
        expect(find.text('Time to study'), findsOneWidget);
        expect(find.text('Continue Studying'), findsOneWidget);
        expect(find.text('Jump back in'), findsOneWidget);
        expect(find.text('Your Progress so far'), findsOneWidget);
        expect(find.text('70%'), findsOneWidget);
        expect(find.text('28 / 40 Cards mastered'), findsOneWidget);

        // AppLifecycleState.resumed updates the greeting when time moves to afternoon/evening.
        currentTime = DateTime(2026, 12, 9, 14, 0);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
        expect(find.text('Good afternoon,'), findsOneWidget);

        currentTime = DateTime(2026, 12, 9, 20, 0);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
        await tester.pump();
        expect(find.text('Good evening,'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('home_resume_button')));
        await tester.pump();
        expect(resumed, isTrue);

        await tester.tap(
          find.byKey(const ValueKey('home_view_all_notes_button')),
        );
        await tester.pump();
        expect(viewedNotes, isTrue);
      },
    );

    testWidgets(
      'renders empty state cleanly with 0 decks, 0 cards, and no sample notes',
      (WidgetTester tester) async {
        await tester.binding.setSurfaceSize(const Size(430, 960));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: const HomeScreen(displayName: 'Alex'),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('No decks yet'), findsOneWidget);
        expect(find.text('0 cards'), findsOneWidget);
        expect(find.text('0%'), findsOneWidget);
        expect(find.text('0 / 0 Cards mastered'), findsOneWidget);
        expect(
          find.text('No notes yet. Tap View All to write your first note.'),
          findsOneWidget,
        );
        expect(find.text('Biology 101'), findsNothing);
        expect(find.text('DFA Basics'), findsNothing);
      },
    );
  });

  group('Cosmic AccountScreen, Profile Modal, and EditProfileScreen', () {
    testWidgets(
      'opens Profile Detail modal, navigates to Edit Profile, updates username, and triggers Sign Out',
      (WidgetTester tester) async {
        bool signedOut = false;

        await tester.binding.setSurfaceSize(const Size(430, 960));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: AccountScreen(
              displayName: 'Student One',
              email: 'student@owli.app',
              onSignOut: () => signedOut = true,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Account'), findsOneWidget);
        expect(find.text('Your Owli profile'), findsOneWidget);
        expect(find.text('Hello there'), findsOneWidget);
        expect(find.text('All set'), findsOneWidget);
        expect(find.text('App Version'), findsOneWidget);
        expect(find.text('v1.0.0 (MVP)'), findsOneWidget);
        expect(find.text('Sync Status'), findsOneWidget);
        expect(find.text('Connected to Firebase'), findsOneWidget);

        // Open Profile Detail modal.
        await tester.tap(find.byKey(const ValueKey('account_profile_card')));
        await tester.pumpAndSettle();

        expect(find.byType(ProfileDetailModal), findsOneWidget);
        expect(find.text('Account Details'), findsOneWidget);
        expect(find.text('Edit Profile'), findsOneWidget);

        // Tap Edit Profile -> EditProfileScreen.
        await tester.tap(
          find.byKey(const ValueKey('profile_modal_edit_button')),
        );
        await tester.pumpAndSettle();

        expect(find.byType(EditProfileScreen), findsOneWidget);
        expect(find.text('Make it yours'), findsOneWidget);
        expect(
          find.text('This is how your name appears in Owli.'),
          findsOneWidget,
        );

        await tester.enterText(
          find.byKey(const ValueKey('edit_profile_username_field')),
          'Cosmic Scholar',
        );
        await tester.tap(
          find.byKey(const ValueKey('edit_profile_save_button')),
        );
        await tester.pumpAndSettle();

        expect(find.text('Save changes?'), findsOneWidget);
        await tester.tap(find.widgetWithText(FilledButton, 'Save Changes'));
        await tester.pumpAndSettle();

        // Back on AccountScreen with updated display name.
        expect(find.text('Cosmic Scholar'), findsOneWidget);

        // Tap Sign Out and confirm Cosmic dialog.
        final Finder signOutBtn = find.byKey(
          const ValueKey('account_sign_out_button'),
        );
        await tester.ensureVisible(signOutBtn);
        await tester.tap(signOutBtn);
        await tester.pumpAndSettle();

        expect(find.text('Sign out?'), findsOneWidget);
        await tester.tap(find.widgetWithText(FilledButton, 'Sign Out'));
        await tester.pumpAndSettle();
        expect(signedOut, isTrue);
      },
    );
  });
}
