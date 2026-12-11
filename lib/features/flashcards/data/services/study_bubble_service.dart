import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/models/deck.dart';
import '../../domain/models/flashcard.dart';
import '../../domain/models/study_progress.dart';
import '../../domain/models/study_streak.dart';
import '../../domain/repositories/study_repository.dart';
import '../../domain/services/pomodoro_timer_controller.dart';

/// Current Android runtime permissions relevant to the Floating Study Bubble
/// and Doomscroll Shield.
class StudyBubblePermissions {
  const StudyBubblePermissions({
    required this.overlayGranted,
    required this.usageAccessGranted,
    this.notificationsGranted = false,
  });

  final bool overlayGranted;
  final bool usageAccessGranted;
  final bool notificationsGranted;
}

/// A selectable distracting app option monitored by the Doomscroll Shield.
class DistractingAppOption {
  const DistractingAppOption({
    required this.packageName,
    required this.label,
    required this.icon,
  });

  final String packageName;
  final String label;
  final IconData icon;
}

/// Persisted Doomscroll Shield preferences.
class DoomscrollShieldConfig {
  const DoomscrollShieldConfig({
    required this.enabled,
    required this.watchedPackages,
    required this.thresholdMinutes,
  });

  final bool enabled;
  final List<String> watchedPackages;
  final int thresholdMinutes;

  static const List<int> thresholdPresets = <int>[1, 5, 15, 20, 30];

  static const List<DistractingAppOption> defaultApps = <DistractingAppOption>[
    DistractingAppOption(
      packageName: 'com.zhiliaoapp.musically',
      label: 'TikTok',
      icon: Icons.music_note_rounded,
    ),
    DistractingAppOption(
      packageName: 'com.instagram.android',
      label: 'Instagram',
      icon: Icons.photo_camera_rounded,
    ),
    DistractingAppOption(
      packageName: 'com.google.android.youtube',
      label: 'YouTube',
      icon: Icons.play_circle_fill_rounded,
    ),
    DistractingAppOption(
      packageName: 'com.facebook.katana',
      label: 'Facebook',
      icon: Icons.public_rounded,
    ),
    DistractingAppOption(
      packageName: 'com.twitter.android',
      label: 'X',
      icon: Icons.alternate_email_rounded,
    ),
    DistractingAppOption(
      packageName: 'com.reddit.frontpage',
      label: 'Reddit',
      icon: Icons.forum_rounded,
    ),
  ];

  static const DoomscrollShieldConfig defaults = DoomscrollShieldConfig(
    enabled: false,
    watchedPackages: <String>[
      'com.zhiliaoapp.musically',
      'com.instagram.android',
      'com.google.android.youtube',
    ],
    thresholdMinutes: 15,
  );

  DoomscrollShieldConfig copyWith({
    bool? enabled,
    List<String>? watchedPackages,
    int? thresholdMinutes,
  }) {
    return DoomscrollShieldConfig(
      enabled: enabled ?? this.enabled,
      watchedPackages: watchedPackages ?? this.watchedPackages,
      thresholdMinutes: thresholdMinutes ?? this.thresholdMinutes,
    );
  }
}

/// Summary returned after syncing flashcards to the floating overlay cache.
class BubbleSyncSummary {
  const BubbleSyncSummary({required this.cardCount, required this.deckCount});

  final int cardCount;
  final int deckCount;
}

/// Flutter bridge wrapping Android's `"com.example.owli/study_bubble"` overlay
/// and Doomscroll Shield service, with safe non-Android/test fallbacks and
/// local [SharedPreferences] persistence.
class StudyBubbleService {
  StudyBubbleService._();

  static const String channelName = 'com.example.owli/study_bubble';
  static const int maxCachedCards = 40;

  static const String _keyShieldEnabled = 'study_bubble_shield_enabled';
  static const String _keyWatchedPackages = 'study_bubble_watched_packages';
  static const String _keyThresholdMinutes = 'study_bubble_threshold_minutes';
  static const String _keySyncedCardCount = 'study_bubble_synced_card_count';

  static final StudyBubbleService instance = StudyBubbleService._();

  static const MethodChannel _channel = MethodChannel(channelName);

  bool _initialized = false;
  VoidCallback? _onRatingsUpdated;
  VoidCallback? _onPomodoroAction;

  /// Allows unit/widget tests to opt in to real [MethodChannel] calls when
  /// registering a `TestDefaultBinaryMessenger` mock handler.
  @visibleForTesting
  bool allowChannelInTests = false;

  static bool get _isFlutterTestBinding {
    try {
      return WidgetsBinding.instance.runtimeType.toString().contains(
        'TestWidgetsFlutterBinding',
      );
    } catch (_) {
      return true;
    }
  }

  bool get isAndroidSupported =>
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.android &&
      (allowChannelInTests || !_isFlutterTestBinding);

  /// Registers the native callback handler on Android so overlay ratings and
  /// Pomodoro quick-control actions sync immediately while Flutter is active.
  void initialize({
    VoidCallback? onRatingsUpdated,
    VoidCallback? onPomodoroAction,
  }) {
    _onRatingsUpdated = onRatingsUpdated;
    _onPomodoroAction = onPomodoroAction;
    if (_initialized) return;
    _initialized = true;
    if (!isAndroidSupported) return;
    try {
      _channel.setMethodCallHandler((MethodCall call) async {
        if (call.method == 'onRatingsUpdated') {
          _onRatingsUpdated?.call();
        } else if (call.method == 'onPomodoroAction') {
          unawaited(reconcilePomodoroFromNative());
          _onPomodoroAction?.call();
        }
      });
    } on MissingPluginException {
      // Safe no-op in widget tests.
    }
  }

  /// Checks whether Android overlay, Usage Access, and notification
  /// permissions are granted.
  Future<StudyBubblePermissions> checkPermissions() async {
    if (!isAndroidSupported) {
      return const StudyBubblePermissions(
        overlayGranted: false,
        usageAccessGranted: false,
        notificationsGranted: false,
      );
    }
    try {
      final Map<Object?, Object?>? raw = await _channel
          .invokeMethod<Map<Object?, Object?>>('checkPermissions');
      return StudyBubblePermissions(
        overlayGranted: raw?['overlayGranted'] == true,
        usageAccessGranted: raw?['usageAccessGranted'] == true,
        notificationsGranted: raw?['notificationsGranted'] == true,
      );
    } on MissingPluginException {
      return const StudyBubblePermissions(
        overlayGranted: false,
        usageAccessGranted: false,
        notificationsGranted: false,
      );
    } on PlatformException {
      return const StudyBubblePermissions(
        overlayGranted: false,
        usageAccessGranted: false,
        notificationsGranted: false,
      );
    }
  }

  /// Requests Android 13+ runtime notification permission for live Pomodoro
  /// lock-screen countdown notifications.
  Future<bool> requestNotificationPermission() async {
    if (!isAndroidSupported) return false;
    try {
      return await _channel.invokeMethod<bool>(
            'requestNotificationPermission',
          ) ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Opens Android's "Display over other apps" settings screen.
  Future<bool> requestOverlayPermission() async {
    if (!isAndroidSupported) return false;
    try {
      return await _channel.invokeMethod<bool>('requestOverlayPermission') ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Opens Android's "Usage access" settings screen.
  Future<bool> requestUsageAccessPermission() async {
    if (!isAndroidSupported) return false;
    try {
      return await _channel.invokeMethod<bool>(
            'requestUsageAccessPermission',
          ) ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Returns whether the native floating bubble service is currently active.
  Future<bool> isBubbleRunning() async {
    if (!isAndroidSupported) return false;
    try {
      return await _channel.invokeMethod<bool>('isBubbleRunning') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Loads persisted Doomscroll Shield settings from [SharedPreferences].
  Future<DoomscrollShieldConfig> loadShieldConfig() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final bool enabled =
        prefs.getBool(_keyShieldEnabled) ??
        DoomscrollShieldConfig.defaults.enabled;
    final List<String> packages =
        prefs.getStringList(_keyWatchedPackages) ??
        DoomscrollShieldConfig.defaults.watchedPackages;
    final int threshold =
        prefs.getInt(_keyThresholdMinutes) ??
        DoomscrollShieldConfig.defaults.thresholdMinutes;
    return DoomscrollShieldConfig(
      enabled: enabled,
      watchedPackages: List<String>.unmodifiable(packages),
      thresholdMinutes: threshold,
    );
  }

  /// Persists Doomscroll Shield settings locally and forwards them to Android.
  /// Returns `true` when Android accepted and started/updated the shield
  /// monitoring service (or when running on a non-Android platform).
  Future<bool> saveShieldConfig(DoomscrollShieldConfig config) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyShieldEnabled, config.enabled);
    await prefs.setStringList(_keyWatchedPackages, config.watchedPackages);
    await prefs.setInt(_keyThresholdMinutes, config.thresholdMinutes);

    if (!isAndroidSupported) return true;
    try {
      return await _channel.invokeMethod<bool>(
            'updateShieldConfig',
            <String, Object>{
              'enabled': config.enabled,
              'watchedPackages': config.watchedPackages,
              'thresholdMinutes': config.thresholdMinutes,
            },
          ) ??
          false;
    } on MissingPluginException {
      // Safe no-op in tests.
      return false;
    } on PlatformException {
      // Ignore native update errors; config remains persisted locally.
      return false;
    }
  }

  /// Restores Doomscroll Shield monitoring on app launch when the user
  /// previously enabled it and Android overlay permission is granted.
  Future<bool> restoreShieldIfEnabled({
    required StudyRepository repository,
  }) async {
    if (!isAndroidSupported) return false;
    final DoomscrollShieldConfig config = await loadShieldConfig();
    if (!config.enabled || config.watchedPackages.isEmpty) return false;

    final StudyBubblePermissions perms = await checkPermissions();
    if (!perms.overlayGranted) return false;

    await syncDueCards(repository);
    return saveShieldConfig(config);
  }

  /// Syncs a Pomodoro state snapshot to the native Study Bubble overlay so it
  /// can render a live progress ring and adapt the Doomscroll Shield locally
  /// with zero per-second channel traffic.
  Future<void> syncPomodoroState({
    required bool isActive,
    required bool isRunning,
    required bool isBreak,
    required int remainingSeconds,
    required int totalSeconds,
    required int? endTimeMs,
  }) async {
    if (!isAndroidSupported) return;
    try {
      await _channel.invokeMethod<bool>('syncPomodoroState', <String, Object?>{
        'isActive': isActive,
        'isRunning': isRunning,
        'isBreak': isBreak,
        'remainingSeconds': remainingSeconds,
        'totalSeconds': totalSeconds,
        'endTimeMs': endTimeMs,
      });
    } on MissingPluginException {
      // Safe no-op on non-Android platforms and tests.
    } on PlatformException {
      // Non-fatal; overlay will resync on the next state transition.
    }
  }

  /// Loads the last synced due-card count persisted locally.
  Future<int> loadLastSyncedCount() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_keySyncedCardCount) ?? 0;
  }

  /// Collects due flashcards (falling back to active flashcards if none are
  /// marked needing review) from [repository] and caches them in the overlay.
  Future<BubbleSyncSummary> syncDueCards(StudyRepository repository) async {
    final List<Map<String, String>> payload = await _collectCardsPayload(
      repository,
    );
    final int deckCount = payload
        .map((Map<String, String> item) => item['deckId']!)
        .toSet()
        .length;

    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_keySyncedCardCount, payload.length);

    if (isAndroidSupported) {
      try {
        await _channel.invokeMethod<bool>('syncDueCards', <String, Object>{
          'cardsJson': jsonEncode(payload),
        });
      } on MissingPluginException {
        // Safe no-op in tests.
      } on PlatformException {
        // Keep local summary intact.
      }
      unawaited(syncHomeWidget(repository: repository));
    }

    return BubbleSyncSummary(cardCount: payload.length, deckCount: deckCount);
  }

  /// Collects due flashcards and the current study streak from [repository]
  /// and pushes them to Android's interactive Home Screen Widget.
  Future<void> syncHomeWidget({required StudyRepository repository}) async {
    if (!isAndroidSupported) return;
    try {
      final List<Map<String, String>> payload = await _collectCardsPayload(
        repository,
      );
      int streakDays = 0;
      try {
        final StudyStreak streak = await repository.fetchStudyStreak();
        streakDays = streak.currentDays;
      } catch (_) {
        // Keep streak at 0 if studyDays rules are not available yet.
      }
      await _channel.invokeMethod<bool>('syncWidgetData', <String, Object>{
        'cardsJson': jsonEncode(payload),
        'streakDays': streakDays,
      });
    } on MissingPluginException {
      // Safe no-op on non-Android platforms and tests.
    } on PlatformException {
      // Non-fatal; widget will resync on the next dashboard refresh.
    } catch (_) {
      // Best-effort sync so widget updates never interrupt callers.
    }
  }

  /// Syncs due cards + shield configuration and starts the floating overlay.
  Future<bool> startBubble({required StudyRepository repository}) async {
    final List<Map<String, String>> payload = await _collectCardsPayload(
      repository,
    );
    final DoomscrollShieldConfig config = await loadShieldConfig();
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_keySyncedCardCount, payload.length);

    if (!isAndroidSupported) return false;
    try {
      return await _channel.invokeMethod<bool>('startBubble', <String, Object>{
            'cardsJson': jsonEncode(payload),
            'shieldEnabled': config.enabled,
            'watchedPackages': config.watchedPackages,
            'thresholdMinutes': config.thresholdMinutes,
          }) ??
          false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Stops the floating Study Bubble foreground service.
  Future<bool> stopBubble() async {
    if (!isAndroidSupported) return true;
    try {
      return await _channel.invokeMethod<bool>('stopBubble') ?? false;
    } on MissingPluginException {
      return true;
    } on PlatformException {
      return false;
    }
  }

  /// Immediately triggers a demo Doomscroll Shield nudge overlay so the user
  /// can preview the experience without waiting for the scroll threshold.
  Future<bool> triggerTestNudge({StudyRepository? repository}) async {
    if (repository != null) {
      await syncDueCards(repository);
    }
    if (!isAndroidSupported) return false;
    try {
      return await _channel.invokeMethod<bool>('triggerTestNudge') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Consumes any flashcard ratings queued by the native overlay while Flutter
  /// was backgrounded and saves them to [repository].
  Future<int> flushPendingRatings(StudyRepository repository) async {
    if (!isAndroidSupported) return 0;

    String? rawJson;
    try {
      rawJson = await _channel.invokeMethod<String>('consumePendingRatings');
    } on MissingPluginException {
      return 0;
    } on PlatformException {
      return 0;
    }

    if (rawJson == null || rawJson.trim().isEmpty) return 0;

    List<dynamic> decoded;
    try {
      final dynamic parsed = jsonDecode(rawJson);
      if (parsed is! List<dynamic>) return 0;
      decoded = parsed;
    } catch (_) {
      return 0;
    }

    if (decoded.isEmpty) return 0;

    final Map<String, Map<String, StudyResult>> byDeck =
        <String, Map<String, StudyResult>>{};
    int totalRatings = 0;

    for (final dynamic item in decoded) {
      if (item is! Map<String, dynamic>) continue;
      final String deckId = (item['deckId'] as String? ?? '').trim();
      final String cardId = (item['cardId'] as String? ?? '').trim();
      final String rawResult = (item['result'] as String? ?? '').trim();
      if (deckId.isEmpty || cardId.isEmpty) continue;

      final StudyResult result = rawResult == 'gotIt'
          ? StudyResult.gotIt
          : StudyResult.stillLearning;
      byDeck.putIfAbsent(deckId, () => <String, StudyResult>{})[cardId] =
          result;
      totalRatings++;
    }

    for (final MapEntry<String, Map<String, StudyResult>> entry
        in byDeck.entries) {
      try {
        await repository.saveSessionResults(
          deckId: entry.key,
          results: entry.value,
        );
      } catch (_) {
        // Best-effort flush per deck so a single missing deck doesn't block
        // saving ratings for other decks.
      }
    }

    return totalRatings;
  }

  /// Consumes any pending Pomodoro snapshot triggered from the native Study
  /// Bubble quick-control bar and applies it to [PomodoroTimerController].
  Future<bool> reconcilePomodoroFromNative() async {
    if (!isAndroidSupported) return false;

    Map<Object?, Object?>? raw;
    try {
      raw = await _channel.invokeMethod<Map<Object?, Object?>>(
        'consumePendingPomodoroState',
      );
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }

    if (raw == null) return false;

    final bool isActive = raw['isActive'] == true;
    final bool isRunning = raw['isRunning'] == true;
    final bool isBreak = raw['isBreak'] == true;
    final int remainingSeconds =
        (raw['remainingSeconds'] as num?)?.toInt() ?? 0;
    final int totalSeconds = (raw['totalSeconds'] as num?)?.toInt() ?? 0;
    final int? endTimeMs = (raw['endTimeMs'] as num?)?.toInt();

    PomodoroTimerController.instance.applyExternalState(
      isActive: isActive,
      isRunning: isRunning,
      isBreak: isBreak,
      remainingSeconds: remainingSeconds,
      totalSeconds: totalSeconds,
      endTimeMs: endTimeMs,
    );
    return true;
  }

  @visibleForTesting
  void resetForTest() {
    _initialized = false;
    _onRatingsUpdated = null;
    _onPomodoroAction = null;
    allowChannelInTests = false;
  }

  Future<List<Map<String, String>>> _collectCardsPayload(
    StudyRepository repository,
  ) async {
    final List<Deck> allDecks = await repository.fetchDecks();
    final List<Deck> activeDecks = allDecks
        .where((Deck deck) => !deck.isInTrash && !deck.isArchived)
        .toList(growable: false);

    final List<Map<String, String>> collected = <Map<String, String>>[];
    final Set<String> seenCardKeys = <String>{};

    // First pass: prioritize cards needing review.
    for (final Deck deck in activeDecks) {
      if (collected.length >= maxCachedCards) break;
      final List<Flashcard> due = await repository.fetchCardsNeedingReview(
        deckId: deck.id,
      );
      for (final Flashcard card in due) {
        if (collected.length >= maxCachedCards) break;
        final String key = '${deck.id}:${card.id}';
        if (seenCardKeys.add(key)) {
          collected.add(<String, String>{
            'deckId': deck.id,
            'deckTitle': deck.title,
            'cardId': card.id,
            'front': card.front,
            'back': card.back,
          });
        }
      }
    }

    // Second pass: if no cards were marked needing review yet, pull active
    // flashcards so the bubble always has fresh cards to quiz.
    if (collected.isEmpty) {
      for (final Deck deck in activeDecks) {
        if (collected.length >= maxCachedCards) break;
        final List<Flashcard> cards = await repository.fetchFlashcards(
          deckId: deck.id,
        );
        for (final Flashcard card in cards) {
          if (collected.length >= maxCachedCards) break;
          final String key = '${deck.id}:${card.id}';
          if (seenCardKeys.add(key)) {
            collected.add(<String, String>{
              'deckId': deck.id,
              'deckTitle': deck.title,
              'cardId': card.id,
              'front': card.front,
              'back': card.back,
            });
          }
        }
      }
    }

    return collected;
  }
}
