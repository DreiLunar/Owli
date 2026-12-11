import 'package:material_ui/material_ui.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/theme/app_typography.dart';
import '../../../../core/widgets/cosmic_widgets.dart';
import '../../data/services/study_bubble_service.dart';
import '../../domain/repositories/study_repository.dart';
import '../widgets/watched_app_brand_icon.dart';

/// Cosmic Purple control center for Android's Floating Owli Study Bubble,
/// permissions checklist (Overlay, Usage Access, Notifications), and 3-state
/// Doomscroll Shield (`Focus`, `Break`, `Idle`) with crisp vector
/// [WatchedAppBrandIcon] app filter chips.
class StudyBubbleScreen extends StatefulWidget {
  const StudyBubbleScreen({super.key, required this.repository, this.service});

  final StudyRepository repository;
  final StudyBubbleService? service;

  @override
  State<StudyBubbleScreen> createState() => _StudyBubbleScreenState();
}

class _StudyBubbleScreenState extends State<StudyBubbleScreen>
    with WidgetsBindingObserver {
  StudyBubbleService get _service =>
      widget.service ?? StudyBubbleService.instance;

  bool _syncing = false;
  bool _togglingBubble = false;
  bool _bubbleRunning = false;
  int _syncedCardCount = 0;
  StudyBubblePermissions _permissions = const StudyBubblePermissions(
    overlayGranted: false,
    usageAccessGranted: false,
    notificationsGranted: false,
  );
  DoomscrollShieldConfig _shieldConfig = DoomscrollShieldConfig.defaults;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadState();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshPermissionsAndStatus();
    }
  }

  Future<void> _loadState() async {
    try {
      final StudyBubblePermissions perms = await _service.checkPermissions();
      final bool running = await _service.isBubbleRunning();
      final DoomscrollShieldConfig config = await _service.loadShieldConfig();
      int syncedCount = await _service.loadLastSyncedCount();
      if (syncedCount == 0) {
        final BubbleSyncSummary summary = await _service.syncDueCards(
          widget.repository,
        );
        syncedCount = summary.cardCount;
      }
      if (!mounted) return;
      setState(() {
        _permissions = perms;
        _bubbleRunning = running;
        _shieldConfig = config;
        _syncedCardCount = syncedCount;
      });
    } catch (_) {
      // Keep default state usable if initial hydration fails.
    }
  }

  Future<void> _refreshPermissionsAndStatus() async {
    final StudyBubblePermissions perms = await _service.checkPermissions();
    if (_service.isAndroidSupported &&
        _shieldConfig.enabled &&
        perms.overlayGranted) {
      await _service.saveShieldConfig(_shieldConfig);
    }
    final bool running = await _service.isBubbleRunning();
    if (!mounted) return;
    setState(() {
      _permissions = perms;
      _bubbleRunning = running;
    });
  }

  Future<void> _grantOverlayPermission() async {
    final bool opened = await _service.requestOverlayPermission();
    if (!mounted) return;
    if (!opened) {
      showCosmicSnackBar(
        context,
        'Overlay permission is available on Android devices.',
      );
    }
  }

  Future<void> _grantUsageAccessPermission() async {
    final bool opened = await _service.requestUsageAccessPermission();
    if (!mounted) return;
    if (!opened) {
      showCosmicSnackBar(
        context,
        'Usage access settings are available on Android devices.',
      );
    }
  }

  Future<void> _grantNotificationPermission() async {
    final bool granted = await _service.requestNotificationPermission();
    if (!mounted) return;
    await _refreshPermissionsAndStatus();
    if (!mounted) return;
    if (!_service.isAndroidSupported) {
      showCosmicSnackBar(
        context,
        'Notification permissions are available on Android devices.',
      );
    } else if (granted) {
      showCosmicSnackBar(
        context,
        'Live Pomodoro lock-screen notifications enabled!',
      );
    }
  }

  Future<void> _syncDueCards() async {
    if (_syncing) return;
    setState(() => _syncing = true);
    try {
      final BubbleSyncSummary summary = await _service.syncDueCards(
        widget.repository,
      );
      if (!mounted) return;
      setState(() {
        _syncedCardCount = summary.cardCount;
        _syncing = false;
      });
      showCosmicSnackBar(
        context,
        summary.cardCount == 0
            ? 'No flashcards found yet. Create a deck to sync!'
            : 'Synced ${summary.cardCount} due cards across ${summary.deckCount} deck${summary.deckCount == 1 ? '' : 's'}.',
      );
    } catch (_) {
      if (!mounted) return;
      setState(() => _syncing = false);
      showCosmicSnackBar(
        context,
        'Could not sync due flashcards right now.',
        isError: true,
      );
    }
  }

  Future<void> _toggleBubble(bool enable) async {
    if (_togglingBubble) return;
    setState(() => _togglingBubble = true);
    try {
      if (enable) {
        final StudyBubblePermissions perms = await _service.checkPermissions();
        if (!mounted) return;
        setState(() => _permissions = perms);

        if (!_service.isAndroidSupported) {
          setState(() => _togglingBubble = false);
          showCosmicSnackBar(
            context,
            'Floating Study Bubble runs on Android devices.',
          );
          return;
        }

        if (!perms.overlayGranted) {
          setState(() => _togglingBubble = false);
          showCosmicSnackBar(
            context,
            'Grant "Display over other apps" first to launch the bubble.',
            isError: true,
          );
          await _service.requestOverlayPermission();
          return;
        }

        final bool started = await _service.startBubble(
          repository: widget.repository,
        );
        final int synced = await _service.loadLastSyncedCount();
        if (!mounted) return;
        setState(() {
          _bubbleRunning = started;
          _syncedCardCount = synced;
          _togglingBubble = false;
        });
        showCosmicSnackBar(
          context,
          started
              ? 'Owli Study Bubble is now floating!'
              : 'Could not start the Study Bubble overlay.',
          isError: !started,
        );
      } else {
        await _service.stopBubble();
        if (!mounted) return;
        setState(() {
          _bubbleRunning = false;
          _togglingBubble = false;
        });
        showCosmicSnackBar(context, 'Owli Study Bubble stopped.');
      }
    } catch (_) {
      if (!mounted) return;
      setState(() => _togglingBubble = false);
      showCosmicSnackBar(
        context,
        'Could not update the Study Bubble.',
        isError: true,
      );
    }
  }

  Future<void> _updateShieldConfig(DoomscrollShieldConfig next) async {
    setState(() => _shieldConfig = next);
    await _service.saveShieldConfig(next);
  }

  Future<void> _toggleShieldEnabled(bool value) async {
    final DoomscrollShieldConfig next = _shieldConfig.copyWith(enabled: value);
    setState(() => _shieldConfig = next);

    if (!_service.isAndroidSupported) {
      await _service.saveShieldConfig(next);
      return;
    }

    if (!value) {
      await _service.saveShieldConfig(next);
      final bool running = await _service.isBubbleRunning();
      if (!mounted) return;
      setState(() => _bubbleRunning = running);
      showCosmicSnackBar(context, 'Doomscroll Shield paused.');
      return;
    }

    final StudyBubblePermissions perms = await _service.checkPermissions();
    if (!mounted) return;
    setState(() => _permissions = perms);

    if (!perms.overlayGranted) {
      await _service.saveShieldConfig(next);
      if (!mounted) return;
      showCosmicSnackBar(
        context,
        'Grant "Display over other apps" so Doomscroll Shield can show pop-ups.',
        isError: true,
      );
      await _service.requestOverlayPermission();
      return;
    }

    final BubbleSyncSummary summary = await _service.syncDueCards(
      widget.repository,
    );
    final bool armed = await _service.saveShieldConfig(next);
    final bool running = await _service.isBubbleRunning();
    if (!mounted) return;
    setState(() {
      _syncedCardCount = summary.cardCount;
      _bubbleRunning = running;
    });

    if (!perms.usageAccessGranted) {
      showCosmicSnackBar(
        context,
        'Grant "Usage access" so Owli can detect distraction apps.',
        isError: true,
      );
      await _service.requestUsageAccessPermission();
      return;
    }

    showCosmicSnackBar(
      context,
      armed
          ? 'Doomscroll Shield active — watching ${next.watchedPackages.length} app${next.watchedPackages.length == 1 ? '' : 's'} (${next.thresholdMinutes}m).'
          : 'Could not start Doomscroll Shield monitoring.',
      isError: !armed,
    );
  }

  Future<void> _toggleWatchedPackage(String packageName, bool selected) async {
    final List<String> updated = List<String>.from(
      _shieldConfig.watchedPackages,
    );
    if (selected) {
      if (!updated.contains(packageName)) {
        updated.add(packageName);
      }
    } else {
      updated.remove(packageName);
    }
    await _updateShieldConfig(_shieldConfig.copyWith(watchedPackages: updated));
  }

  Future<void> _previewShieldNudge() async {
    final bool triggered = await _service.triggerTestNudge(
      repository: widget.repository,
    );
    final bool running = await _service.isBubbleRunning();
    if (!mounted) return;
    if (triggered) {
      setState(() => _bubbleRunning = running);
      showCosmicSnackBar(
        context,
        'Doomscroll Shield nudge launched on screen!',
      );
    } else if (!_service.isAndroidSupported) {
      showCosmicSnackBar(
        context,
        'Preview nudge: "You\'ve been scrolling — knock out 3 quick cards?"',
      );
    } else {
      showCosmicSnackBar(
        context,
        'Grant "Display over other apps" to preview the Shield nudge.',
        isError: true,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return CosmicBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: SafeArea(
          child: Column(
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 16, 6),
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
                            'Study Bubble',
                            style: AppTypography.screenTitle(),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Floating flashcards & Doomscroll Shield',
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
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
                  children: <Widget>[
                    // Card 1: Permissions Checklist
                    CosmicEntrance(
                      index: 0,
                      child: _sectionCard(
                        title: 'Permissions checklist',
                        icon: Icons.verified_user_rounded,
                        tone: CosmicBadgeTone.violet,
                        child: Column(
                          children: <Widget>[
                            _permissionRow(
                              title: 'Display over other apps',
                              subtitle: 'Lets Owli float above your study & social apps',
                              granted: _permissions.overlayGranted,
                              ungrantedLabel: 'Required',
                              buttonKey: const ValueKey(
                                'bubble_grant_overlay_button',
                              ),
                              onGrant: _grantOverlayPermission,
                            ),
                            const Divider(
                              height: 22,
                              color: AppColors.lavenderBorder,
                            ),
                            _permissionRow(
                              title: 'Usage access',
                              subtitle: 'Detects long scrolling sessions for Doomscroll Shield',
                              granted: _permissions.usageAccessGranted,
                              ungrantedLabel: 'For Shield',
                              buttonKey: const ValueKey(
                                'bubble_grant_usage_button',
                              ),
                              onGrant: _grantUsageAccessPermission,
                            ),
                            const Divider(
                              height: 22,
                              color: AppColors.lavenderBorder,
                            ),
                            _permissionRow(
                              title: 'Notifications',
                              subtitle: 'Shows live Pomodoro countdown & controls on lock screen',
                              granted: _permissions.notificationsGranted,
                              ungrantedLabel: 'For Timer',
                              buttonKey: const ValueKey(
                                'bubble_grant_notifications_button',
                              ),
                              onGrant: _grantNotificationPermission,
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    // Card 2: Floating Study Bubble
                    CosmicEntrance(
                      index: 1,
                      child: _sectionCard(
                        title: 'Floating Study Bubble',
                        icon: Icons.bubble_chart_rounded,
                        tone: CosmicBadgeTone.aqua,
                        showBackPlate: true,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            SwitchListTile(
                              key: const ValueKey('bubble_active_switch'),
                              contentPadding: EdgeInsets.zero,
                              activeThumbColor: AppColors.cosmicViolet,
                              title: Text(
                                _bubbleRunning
                                    ? 'Bubble is floating'
                                    : 'Start floating bubble',
                                style: AppTypography.cardTitle(),
                              ),
                              subtitle: Text(
                                _bubbleRunning
                                    ? 'Tap the floating Owli icon anytime to quiz.'
                                    : 'Drag to either screen edge and tap for quick cards.',
                                style: AppTypography.bodyMuted(),
                              ),
                              value: _bubbleRunning,
                              onChanged: _togglingBubble ? null : _toggleBubble,
                            ),
                            const SizedBox(height: 10),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 10,
                              ),
                              decoration: BoxDecoration(
                                color: AppColors.softLavender,
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(
                                  color: AppColors.lavenderBorder,
                                ),
                              ),
                              child: Row(
                                children: <Widget>[
                                  const Icon(
                                    Icons.style_rounded,
                                    size: 18,
                                    color: AppColors.primaryPurple,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      '$_syncedCardCount due card${_syncedCardCount == 1 ? '' : 's'} synced',
                                      key: const ValueKey(
                                        'bubble_synced_cards_count',
                                      ),
                                      style: AppTypography.body().copyWith(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 12),
                            OutlinedButton.icon(
                              key: const ValueKey('bubble_sync_cards_button'),
                              onPressed: _syncing ? null : _syncDueCards,
                              style: OutlinedButton.styleFrom(
                                foregroundColor: AppColors.cosmicViolet,
                                backgroundColor: AppColors.softLavender,
                                side: const BorderSide(
                                  color: AppColors.lavenderBorder,
                                ),
                                padding: const EdgeInsets.symmetric(
                                  vertical: 12,
                                ),
                                shape: const StadiumBorder(),
                              ),
                              icon: _syncing
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: AppColors.cosmicViolet,
                                      ),
                                    )
                                  : const Icon(Icons.sync_rounded),
                              label: Text(
                                _syncing ? 'Syncing...' : 'Sync Due Cards',
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    // Card 3: Doomscroll Shield
                    CosmicEntrance(
                      index: 2,
                      child: _sectionCard(
                        title: 'Doomscroll Shield',
                        icon: Icons.shield_rounded,
                        tone: CosmicBadgeTone.amber,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            SwitchListTile(
                              key: const ValueKey('shield_enabled_switch'),
                              contentPadding: EdgeInsets.zero,
                              activeThumbColor: AppColors.cosmicViolet,
                              title: Text(
                                'Enable Doomscroll Shield',
                                style: AppTypography.cardTitle(),
                              ),
                              subtitle: Text(
                                'Gently pop open 3 quick flashcards after long scrolling.',
                                style: AppTypography.bodyMuted(),
                              ),
                              value: _shieldConfig.enabled,
                              onChanged: _toggleShieldEnabled,
                            ),
                            const SizedBox(height: 12),
                            Text(
                              'Watched apps',
                              style: AppTypography.label(
                                color: AppColors.deepPlum,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: DoomscrollShieldConfig.defaultApps
                                  .map((DistractingAppOption app) {
                                    final bool selected = _shieldConfig
                                        .watchedPackages
                                        .contains(app.packageName);
                                    return FilterChip(
                                      key: ValueKey(
                                        'shield_app_${app.packageName}',
                                      ),
                                      showCheckmark: false,
                                      avatar: WatchedAppBrandIcon(
                                        packageName: app.packageName,
                                        selected: selected,
                                        size: 18,
                                        color: selected
                                            ? Colors.white
                                            : AppColors.deepPlum,
                                        fallbackIcon: app.icon,
                                      ),
                                      label: Text(app.label),
                                      selected: selected,
                                      selectedColor: AppColors.cosmicViolet,
                                      checkmarkColor: Colors.white,
                                      backgroundColor: AppColors.softLavender,
                                      side: BorderSide(
                                        color: selected
                                            ? AppColors.cosmicViolet
                                            : AppColors.lavenderBorder,
                                      ),
                                      labelStyle: AppTypography.caption(
                                        color: selected
                                            ? Colors.white
                                            : AppColors.deepPlum,
                                      ).copyWith(fontWeight: FontWeight.w700),
                                      onSelected: (bool next) =>
                                          _toggleWatchedPackage(
                                            app.packageName,
                                            next,
                                          ),
                                    );
                                  })
                                  .toList(growable: false),
                            ),
                            const SizedBox(height: 16),
                            Text(
                              'Nudge after scrolling',
                              style: AppTypography.label(
                                color: AppColors.deepPlum,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: DoomscrollShieldConfig.thresholdPresets
                                  .map((int minutes) {
                                    final bool selected =
                                        _shieldConfig.thresholdMinutes ==
                                        minutes;
                                    return ChoiceChip(
                                      key: ValueKey(
                                        'shield_threshold_$minutes',
                                      ),
                                      label: Text('${minutes}m'),
                                      selected: selected,
                                      selectedColor: AppColors.warmGold,
                                      checkmarkColor: Colors.white,
                                      backgroundColor: AppColors.softLavender,
                                      side: BorderSide(
                                        color: selected
                                            ? AppColors.warmGold
                                            : AppColors.lavenderBorder,
                                      ),
                                      labelStyle: AppTypography.caption(
                                        color: selected
                                            ? Colors.white
                                            : AppColors.deepPlum,
                                      ).copyWith(fontWeight: FontWeight.w700),
                                      onSelected: (_) => _updateShieldConfig(
                                        _shieldConfig.copyWith(
                                          thresholdMinutes: minutes,
                                        ),
                                      ),
                                    );
                                  })
                                  .toList(growable: false),
                            ),
                            const SizedBox(height: 16),
                            FilledButton.icon(
                              key: const ValueKey(
                                'shield_preview_nudge_button',
                              ),
                              onPressed: _previewShieldNudge,
                              style: FilledButton.styleFrom(
                                backgroundColor: AppColors.primaryPurple,
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(
                                  vertical: 13,
                                ),
                                shape: const StadiumBorder(),
                              ),
                              icon: const Icon(
                                Icons.auto_awesome_rounded,
                                size: 18,
                              ),
                              label: const Text('Preview Shield Nudge'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _permissionRow({
    required String title,
    required String subtitle,
    required bool granted,
    required String ungrantedLabel,
    required Key buttonKey,
    required VoidCallback onGrant,
  }) {
    final Color pillBg = granted
        ? AppColors.positiveMint.withValues(alpha: 0.14)
        : AppColors.warmCream;
    final Color pillFg = granted
        ? AppColors.positiveMint
        : AppColors.warmCreamForeground;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  Text(title, style: AppTypography.cardTitle()),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: pillBg,
                      borderRadius: BorderRadius.circular(
                        AppSpacing.radiusPill,
                      ),
                    ),
                    child: Text(
                      granted ? 'Granted' : ungrantedLabel,
                      style: AppTypography.caption(color: pillFg)
                          .copyWith(fontWeight: FontWeight.w800, fontSize: 11),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 3),
              Text(subtitle, style: AppTypography.caption()),
            ],
          ),
        ),
        const SizedBox(width: 10),
        if (granted)
          const Icon(
            Icons.check_circle_rounded,
            color: AppColors.positiveMint,
            size: 24,
          )
        else
          OutlinedButton(
            key: buttonKey,
            onPressed: onGrant,
            style: OutlinedButton.styleFrom(
              foregroundColor: AppColors.cosmicViolet,
              backgroundColor: AppColors.softLavender,
              side: const BorderSide(color: AppColors.lavenderBorder),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              minimumSize: const Size(0, 36),
              shape: const StadiumBorder(),
            ),
            child: const Text(
              'Grant',
              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
            ),
          ),
      ],
    );
  }

  Widget _sectionCard({
    required String title,
    required IconData icon,
    required CosmicBadgeTone tone,
    required Widget child,
    bool showBackPlate = false,
  }) {
    return CosmicCard(
      showBackPlate: showBackPlate,
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              CosmicIconBadge(
                icon: icon,
                tone: tone,
                size: 42,
                iconSize: 21,
                borderRadius: BorderRadius.circular(14),
              ),
              const SizedBox(width: 12),
              Expanded(child: Text(title, style: AppTypography.sectionTitle())),
            ],
          ),
          const SizedBox(height: 16),
          child,
        ],
      ),
    );
  }
}
