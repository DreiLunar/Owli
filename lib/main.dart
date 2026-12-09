import 'package:firebase_app_check/firebase_app_check.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'core/accessibility/accessibility_preferences.dart';
import 'core/router/app_router.dart';
import 'core/services/owli_sound_service.dart';
import 'core/theme/app_theme.dart';
import 'core/widgets/cosmic_splash_overlay.dart';
import 'features/flashcards/data/services/study_reminder_service.dart';

import 'firebase_options.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      statusBarBrightness: Brightness.dark,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarDividerColor: Colors.transparent,
      systemNavigationBarIconBrightness: Brightness.light,
    ),
  );

  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    await FirebaseAppCheck.instance.activate(
      providerAndroid: kDebugMode
          ? const AndroidDebugProvider()
          : const AndroidPlayIntegrityProvider(),
    );
  }
  await StudyReminderService.instance.initialize();
  await AccessibilityPreferences.instance.load();
  await OwliSoundService.instance.loadPreference();

  runApp(const ProviderScope(child: MyApp()));
}

class MyApp extends ConsumerWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AccessibilityPreferences accessibility =
        AccessibilityPreferences.instance;
    return AnimatedBuilder(
      animation: accessibility,
      builder: (BuildContext context, Widget? child) {
        return MaterialApp.router(
          title: 'Owli',
          debugShowCheckedModeBanner: false,
          routerConfig: ref.watch(routerProvider),
          theme: AppTheme.light,
          darkTheme: AppTheme.dark,
          themeMode: ThemeMode.system,
          builder: (BuildContext context, Widget? child) {
            final MediaQueryData media = MediaQuery.of(context);
            final double systemScale = media.textScaler.scale(1.0);
            return Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1200),
                child: SizedBox.expand(
                  child: MediaQuery(
                    data: media.copyWith(
                      textScaler: TextScaler.linear(
                        systemScale * accessibility.textScale,
                      ),
                      highContrast:
                          media.highContrast || accessibility.highContrast,
                      disableAnimations:
                          media.disableAnimations || accessibility.reducedMotion,
                    ),
                    child: CosmicSplashOverlay(
                      child: child ?? const SizedBox.shrink(),
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}
