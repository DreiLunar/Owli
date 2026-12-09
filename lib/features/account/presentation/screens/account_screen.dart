import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../../core/accessibility/accessibility_preferences.dart';
import '../../../../core/services/owli_sound_service.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/theme/app_typography.dart';
import '../../../../core/widgets/cosmic_widgets.dart';
import '../../../auth/data/auth_repository.dart';
import '../../data/account_data_export_service.dart';
import '../widgets/profile_detail_modal.dart';
import 'edit_profile_screen.dart';

/// Cosmic Purple Account tab wired to [ProfileDetailModal],
/// [EditProfileScreen], and sign-out actions.
class AccountScreen extends StatefulWidget {
  const AccountScreen({
    super.key,
    this.displayName,
    this.email,
    this.onSignOut,
    this.onSignOutAsync,
    this.notesCount = 12,
    this.decksCount = 4,
    this.learnedCount = 28,
    this.showBackground = true,
  });

  final String? displayName;
  final String? email;
  final VoidCallback? onSignOut;
  final Future<void> Function()? onSignOutAsync;
  final int notesCount;
  final int decksCount;
  final int learnedCount;
  final bool showBackground;

  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen> {
  String? _editedDisplayName;
  bool _isSigningOut = false;
  bool _isDeletingAccount = false;
  bool _isExportingData = false;

  @override
  void didUpdateWidget(covariant AccountScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.displayName != widget.displayName &&
        widget.displayName != null &&
        widget.displayName!.trim().isNotEmpty) {
      _editedDisplayName = null;
    }
  }

  User? get _currentUser =>
      Firebase.apps.isNotEmpty ? FirebaseAuth.instance.currentUser : null;

  String get _resolvedName {
    if (_editedDisplayName != null && _editedDisplayName!.trim().isNotEmpty) {
      return _editedDisplayName!.trim();
    }
    if (widget.displayName != null && widget.displayName!.trim().isNotEmpty) {
      return widget.displayName!.trim();
    }
    final String? firebaseName = _currentUser?.displayName?.trim();
    if (firebaseName != null && firebaseName.isNotEmpty) {
      return firebaseName;
    }
    return 'User Name';
  }

  String get _resolvedEmail {
    if (widget.email != null && widget.email!.trim().isNotEmpty) {
      return widget.email!.trim();
    }
    final String? firebaseEmail = _currentUser?.email?.trim();
    if (firebaseEmail != null && firebaseEmail.isNotEmpty) {
      return firebaseEmail;
    }
    return 'student@email.com';
  }

  Future<void> _signOut() async {
    if (_isSigningOut) return;
    final bool? confirmed = await showCosmicConfirmDialog(
      context,
      title: 'Sign out?',
      message: 'You can sign back in at any time.',
      confirmLabel: 'Sign Out',
      isDestructive: false,
    );
    if (!mounted || confirmed != true) return;

    setState(() => _isSigningOut = true);
    try {
      if (widget.onSignOutAsync != null) {
        await widget.onSignOutAsync!();
        return;
      }
      if (widget.onSignOut != null) {
        widget.onSignOut!();
        return;
      }
      if (Firebase.apps.isNotEmpty) {
        await AuthRepository().signOut();
      }
      if (!mounted) return;
      GoRouter.maybeOf(context)?.go('/login');
    } catch (error) {
      if (mounted) {
        showCosmicSnackBar(
          context,
          'Could not sign out: $error',
          isError: true,
        );
      }
    } finally {
      if (mounted) setState(() => _isSigningOut = false);
    }
  }

  Future<void> _openAccessibilitySettings() async {
    final AccessibilityPreferences preferences =
        AccessibilityPreferences.instance;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: const Color(0xFF140933).withValues(alpha: 0.72),
      builder: (BuildContext sheetContext) => StatefulBuilder(
        builder: (BuildContext context, StateSetter setSheetState) {
          final int percent = (preferences.textScale * 100).round();
          return Material(
            color: AppColors.cardSurface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            clipBehavior: Clip.antiAlias,
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(22, 12, 22, 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    Center(
                      child: Container(
                        width: 44,
                        height: 4.5,
                        decoration: BoxDecoration(
                          color: AppColors.lavenderBorder,
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                    ),
                    const SizedBox(height: 18),
                    Row(
                      children: <Widget>[
                        Container(
                          width: 44,
                          height: 44,
                          decoration: const BoxDecoration(
                            color: AppColors.softLavender,
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.accessibility_new_rounded,
                            color: AppColors.cosmicViolet,
                            size: 22,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                'Accessibility',
                                style: AppTypography.sectionTitle(),
                              ),
                              Text(
                                'Customize readability and motion',
                                style: AppTypography.caption(),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    Container(
                      padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
                      decoration: BoxDecoration(
                        color: AppColors.softLavender,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: AppColors.lavenderBorder),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Row(
                            children: <Widget>[
                              Expanded(
                                child: Text(
                                  'Text size · $percent%',
                                  style: AppTypography.cardTitle().copyWith(
                                    fontSize: 14.5,
                                  ),
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: AppColors.cardSurface,
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(
                                    color: AppColors.lavenderBorder,
                                  ),
                                ),
                                child: Text(
                                  '$percent%',
                                  style: AppTypography.label(),
                                ),
                              ),
                            ],
                          ),
                          SliderTheme(
                            data: SliderTheme.of(context).copyWith(
                              activeTrackColor: AppColors.cosmicViolet,
                              inactiveTrackColor: AppColors.lavenderBorder,
                              thumbColor: AppColors.cosmicViolet,
                              overlayColor: AppColors.cosmicViolet.withValues(
                                alpha: 0.16,
                              ),
                            ),
                            child: Slider(
                              value: preferences.textScale,
                              min: 0.9,
                              max: 1.6,
                              divisions: 7,
                              label: '$percent%',
                              onChanged: (double value) async {
                                await preferences.setTextScale(value);
                                setSheetState(() {});
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    SwitchListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                      activeThumbColor: AppColors.cosmicViolet,
                      activeTrackColor: AppColors.softLavender,
                      title: Text(
                        'High contrast',
                        style: AppTypography.cardTitle().copyWith(fontSize: 15),
                      ),
                      subtitle: Text(
                        'Enable high-contrast accessibility behavior.',
                        style: AppTypography.bodyMuted().copyWith(fontSize: 13),
                      ),
                      value: preferences.highContrast,
                      onChanged: (bool value) async {
                        await preferences.setHighContrast(value);
                        setSheetState(() {});
                      },
                    ),
                    SwitchListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
                      activeThumbColor: AppColors.cosmicViolet,
                      activeTrackColor: AppColors.softLavender,
                      title: Text(
                        'Reduce motion',
                        style: AppTypography.cardTitle().copyWith(fontSize: 15),
                      ),
                      subtitle: Text(
                        'Reduce non-essential app animations.',
                        style: AppTypography.bodyMuted().copyWith(fontSize: 13),
                      ),
                      value: preferences.reducedMotion,
                      onChanged: (bool value) async {
                        await preferences.setReducedMotion(value);
                        setSheetState(() {});
                      },
                    ),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: () => Navigator.of(sheetContext).pop(),
                      style: FilledButton.styleFrom(
                        backgroundColor: AppColors.cosmicViolet,
                        foregroundColor: Colors.white,
                        minimumSize: const Size(double.infinity, 48),
                        shape: const StadiumBorder(),
                      ),
                      child: const Text(
                        'Done',
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _exportData() async {
    if (_isExportingData) return;
    final AccountExportFormat? format = await showDialog<AccountExportFormat>(
      context: context,
      barrierColor: const Color(0xFF140933).withValues(alpha: 0.72),
      builder: (BuildContext dialogContext) => Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        child: CosmicModalEntrance(
          child: Container(
            width: double.infinity,
            decoration: BoxDecoration(
              color: AppColors.cardSurface,
              borderRadius: BorderRadius.circular(AppSpacing.radiusCard),
              border: Border.all(color: AppColors.lavenderBorder, width: 1.4),
              boxShadow: <BoxShadow>[
                BoxShadow(
                  color: AppColors.cosmicGradientBottom.withValues(alpha: 0.34),
                  blurRadius: 32,
                  offset: const Offset(0, 12),
                ),
              ],
            ),
            padding: const EdgeInsets.fromLTRB(22, 24, 22, 22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Center(
                  child: Container(
                    width: 56,
                    height: 56,
                    decoration: const BoxDecoration(
                      color: AppColors.softLavender,
                      shape: BoxShape.circle,
                    ),
                    alignment: Alignment.center,
                    child: const Icon(
                      Icons.download_outlined,
                      color: AppColors.cosmicViolet,
                      size: 28,
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'Export your Owli data',
                  textAlign: TextAlign.center,
                  style: AppTypography.sectionTitle().copyWith(fontSize: 20),
                ),
                const SizedBox(height: 8),
                Text(
                  'Choose a format for your profile, notes, subjects, decks, cards, and study history.',
                  textAlign: TextAlign.center,
                  style: AppTypography.bodyMuted(),
                ),
                const SizedBox(height: 22),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: FilledButton(
                        onPressed: () =>
                            Navigator.of(dialogContext)
                                .pop(AccountExportFormat.csv),
                        style: FilledButton.styleFrom(
                          backgroundColor: AppColors.softLavender,
                          foregroundColor: AppColors.deepPlum,
                          minimumSize: const Size(0, 48),
                          shape: const StadiumBorder(),
                        ),
                        child: const Text(
                          'CSV',
                          style: TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton(
                        onPressed: () =>
                            Navigator.of(dialogContext)
                                .pop(AccountExportFormat.json),
                        style: FilledButton.styleFrom(
                          backgroundColor: AppColors.cosmicViolet,
                          foregroundColor: Colors.white,
                          minimumSize: const Size(0, 48),
                          shape: const StadiumBorder(),
                        ),
                        child: const Text(
                          'JSON',
                          style: TextStyle(fontWeight: FontWeight.w800),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (!mounted || format == null) return;

    setState(() => _isExportingData = true);
    try {
      final bool saved = await AccountDataExportService().export(format);
      if (mounted && saved) {
        showCosmicSnackBar(context, 'Data export saved.');
      }
    } catch (error) {
      if (mounted) {
        showCosmicSnackBar(
          context,
          'Could not export data: $error',
          isError: true,
        );
      }
    } finally {
      if (mounted) setState(() => _isExportingData = false);
    }
  }

  Future<void> _deleteAccount() async {
    final User? user = _currentUser;
    if (user == null || _isDeletingAccount) return;
    final List<String> providerIds = user.providerData
        .map((UserInfo provider) => provider.providerId)
        .where(
          (String providerId) =>
              !<String>{'phone', 'firebase', 'anonymous'}.contains(providerId),
        )
        .toSet()
        .toList(growable: false);
    if (providerIds.isEmpty) {
      showCosmicSnackBar(
        context,
        'This sign-in provider cannot reauthenticate inside the app yet.',
        isError: true,
      );
      return;
    }

    final String? providerId = await showDialog<String>(
      context: context,
      barrierColor: const Color(0xFF140933).withValues(alpha: 0.72),
      builder: (BuildContext dialogContext) => Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        child: CosmicModalEntrance(
          child: Container(
            width: double.infinity,
            decoration: BoxDecoration(
              color: AppColors.cardSurface,
              borderRadius: BorderRadius.circular(AppSpacing.radiusCard),
              border: Border.all(color: AppColors.lavenderBorder, width: 1.4),
              boxShadow: <BoxShadow>[
                BoxShadow(
                  color: AppColors.cosmicGradientBottom.withValues(alpha: 0.34),
                  blurRadius: 32,
                  offset: const Offset(0, 12),
                ),
              ],
            ),
            padding: const EdgeInsets.fromLTRB(22, 24, 22, 22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Center(
                  child: Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(
                      color: AppColors.destructiveRed.withValues(alpha: 0.12),
                      shape: BoxShape.circle,
                    ),
                    alignment: Alignment.center,
                    child: const Icon(
                      Icons.warning_amber_rounded,
                      color: AppColors.destructiveRed,
                      size: 28,
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'Delete your account?',
                  textAlign: TextAlign.center,
                  style: AppTypography.sectionTitle().copyWith(fontSize: 20),
                ),
                const SizedBox(height: 8),
                Text(
                  'This permanently deletes your Owli data. Reauthenticate with a linked sign-in provider to confirm.',
                  textAlign: TextAlign.center,
                  style: AppTypography.bodyMuted(),
                ),
                const SizedBox(height: 18),
                ...providerIds.map(
                  (String id) => Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: OutlinedButton.icon(
                      onPressed: () => Navigator.of(dialogContext).pop(id),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColors.deepPlum,
                        backgroundColor: AppColors.softLavender,
                        side: const BorderSide(color: AppColors.lavenderBorder),
                        minimumSize: const Size(double.infinity, 48),
                        shape: const StadiumBorder(),
                      ),
                      icon: Icon(
                        id == 'password'
                            ? Icons.password_rounded
                            : Icons.verified_user_outlined,
                        color: AppColors.cosmicViolet,
                      ),
                      label: Text(
                        'Continue with ${_providerDisplayName(id)}',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  ),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  style: FilledButton.styleFrom(
                    backgroundColor: AppColors.softLavender,
                    foregroundColor: AppColors.deepPlum,
                    minimumSize: const Size(double.infinity, 46),
                    shape: const StadiumBorder(),
                  ),
                  child: const Text(
                    'Cancel',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (!mounted || providerId == null) return;

    String? password;
    if (providerId == 'password') {
      final TextEditingController passwordController = TextEditingController();
      password = await showDialog<String>(
        context: context,
        barrierColor: const Color(0xFF140933).withValues(alpha: 0.72),
        builder: (BuildContext dialogContext) => Dialog(
          backgroundColor: Colors.transparent,
          elevation: 0,
          insetPadding: const EdgeInsets.symmetric(
            horizontal: 24,
            vertical: 24,
          ),
          child: CosmicModalEntrance(
            child: Container(
              width: double.infinity,
              decoration: BoxDecoration(
                color: AppColors.cardSurface,
                borderRadius: BorderRadius.circular(AppSpacing.radiusCard),
                border: Border.all(color: AppColors.lavenderBorder, width: 1.4),
                boxShadow: <BoxShadow>[
                  BoxShadow(
                    color: AppColors.cosmicGradientBottom.withValues(
                      alpha: 0.34,
                    ),
                    blurRadius: 32,
                    offset: const Offset(0, 12),
                  ),
                ],
              ),
              padding: const EdgeInsets.fromLTRB(22, 24, 22, 22),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Text(
                    'Confirm account deletion',
                    textAlign: TextAlign.center,
                    style: AppTypography.sectionTitle().copyWith(fontSize: 20),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: passwordController,
                    obscureText: true,
                    autofocus: true,
                    style: AppTypography.body(),
                    decoration: const InputDecoration(
                      labelText: 'Current password',
                    ),
                  ),
                  const SizedBox(height: 20),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: FilledButton(
                          onPressed: () => Navigator.of(dialogContext).pop(),
                          style: FilledButton.styleFrom(
                            backgroundColor: AppColors.softLavender,
                            foregroundColor: AppColors.deepPlum,
                            minimumSize: const Size(0, 48),
                            shape: const StadiumBorder(),
                          ),
                          child: const Text(
                            'Cancel',
                            style: TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: FilledButton(
                          style: FilledButton.styleFrom(
                            backgroundColor: AppColors.destructiveRed,
                            foregroundColor: Colors.white,
                            minimumSize: const Size(0, 48),
                            shape: const StadiumBorder(),
                          ),
                          onPressed: () =>
                              Navigator.of(dialogContext)
                                  .pop(passwordController.text),
                          child: const Text(
                            'Continue',
                            style: TextStyle(fontWeight: FontWeight.w800),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      passwordController.dispose();
      if (!mounted || password == null) return;
      if (password.isEmpty) {
        showCosmicSnackBar(
          context,
          'Enter your password to continue.',
          isError: true,
        );
        return;
      }
    }

    setState(() => _isDeletingAccount = true);
    try {
      await AuthRepository().deleteAccount(
        providerId: providerId,
        password: password,
      );
    } catch (error) {
      if (mounted) {
        showCosmicSnackBar(
          context,
          'Account deletion could not finish: $error',
          isError: true,
        );
      }
    } finally {
      if (mounted) setState(() => _isDeletingAccount = false);
    }
  }

  String _providerDisplayName(String providerId) {
    if (providerId == 'password') return 'Email and password';
    final String name = providerId.split('.').first;
    if (name.isEmpty) return 'your account';
    return '${name[0].toUpperCase()}${name.substring(1)}';
  }

  Future<void> _openProfileModal() async {
    final ProfileModalAction? action = await showProfileDetailModal(
      context,
      displayName: _resolvedName,
      email: _resolvedEmail,
      notesCount: widget.notesCount,
      decksCount: widget.decksCount,
      learnedCount: widget.learnedCount,
    );

    if (!mounted || action == null) return;
    switch (action) {
      case ProfileModalAction.editProfile:
        await _openEditProfile();
      case ProfileModalAction.signOut:
        await _signOut();
    }
  }

  Future<void> _openEditProfile() async {
    final String? updatedName = await Navigator.of(context).push<String>(
      MaterialPageRoute<String>(
        builder: (_) => EditProfileScreen(
          initialUsername: _resolvedName,
          onSaveUsername: Firebase.apps.isNotEmpty
              ? AuthRepository().updateDisplayName
              : null,
        ),
      ),
    );
    if (!mounted || updatedName == null || updatedName.trim().isEmpty) return;
    setState(() => _editedDisplayName = updatedName.trim());
  }

  @override
  Widget build(BuildContext context) {
    final String resolvedName = _resolvedName;
    final String resolvedEmail = _resolvedEmail;

    final Widget scaffold = Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        bottom: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 116),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: <Widget>[
                  const OwliMascotBadge(size: 88, showOrbits: true),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text('Account', style: AppTypography.display()),
                        const SizedBox(height: 2),
                        Text(
                          'Your Owli profile',
                          style: AppTypography.screenSubtitle(),
                        ),
                        const SizedBox(height: 10),
                        const FloatingTagPill(
                          label: 'Hello there',
                          dotColor: AppColors.warmGold,
                          tiltDegrees: -2.5,
                        ),
                        const SizedBox(height: 6),
                        const Padding(
                          padding: EdgeInsets.only(left: 56),
                          child: FloatingTagPill(
                            label: 'All set',
                            dotColor: AppColors.brightAqua,
                            tiltDegrees: 2.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              CosmicEntrance(
                index: 1,
                child: CosmicCard(
                  key: const ValueKey('account_profile_card'),
                  showBackPlate: true,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 18,
                  ),
                  onTap: _openProfileModal,
                  child: Row(
                    children: <Widget>[
                      Container(
                        width: 56,
                        height: 56,
                        padding: const EdgeInsets.all(4),
                        decoration: const BoxDecoration(
                          color: AppColors.softLavender,
                          shape: BoxShape.circle,
                        ),
                        child: const DecoratedBox(
                          decoration: BoxDecoration(
                            color: AppColors.cosmicViolet,
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            Icons.person_outline_rounded,
                            color: Colors.white,
                            size: 26,
                          ),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              resolvedName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTypography.sectionTitle().copyWith(
                                fontSize: 19,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              resolvedEmail,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTypography.bodyMuted().copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      const Icon(
                        Icons.chevron_right_rounded,
                        color: AppColors.deepPlum,
                        size: 28,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Text(
                'App Info',
                style: AppTypography.sectionTitle(color: Colors.white)
                    .copyWith(fontSize: 17),
              ),
              const SizedBox(height: 10),
              const CosmicEntrance(
                index: 2,
                child: _AppInfoCard(
                  icon: Icons.auto_awesome_outlined,
                  iconBackground: AppColors.softLavender,
                  iconColor: AppColors.cosmicViolet,
                  label: 'App Version',
                  value: 'v1.0.0 (MVP)',
                ),
              ),
              const SizedBox(height: 10),
              const CosmicEntrance(
                index: 3,
                child: _AppInfoCard(
                  icon: Icons.check_rounded,
                  iconBackground: AppColors.warmCream,
                  iconColor: AppColors.warmCreamForeground,
                  label: 'Sync Status',
                  value: 'Connected to Firebase',
                ),
              ),
              const SizedBox(height: 10),
              CosmicEntrance(
                index: 4,
                child: _SoundEffectsToggleCard(
                  onOpenSettings: () =>
                      unawaited(showSoundHapticsSettingsSheet(context)),
                  onToggle: (bool enabled) async {
                    await OwliSoundService.instance.setMasterEnabled(enabled);
                    if (enabled) {
                      unawaited(OwliSoundService.instance.playHoot());
                    }
                  },
                ),
              ),
              const SizedBox(height: 14),
              OutlinedButton.icon(
                key: const ValueKey('account_accessibility_button'),
                onPressed: _openAccessibilitySettings,
                icon: const Icon(Icons.accessibility_new_rounded),
                label: const Text(
                  'Accessibility Settings',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                style: OutlinedButton.styleFrom(
                  backgroundColor: Colors.white.withValues(alpha: 0.14),
                  foregroundColor: Colors.white,
                  side: BorderSide(
                    color: AppColors.moonLavender.withValues(alpha: 0.55),
                    width: 1.2,
                  ),
                  minimumSize: const Size(double.infinity, 48),
                  shape: const StadiumBorder(),
                ),
              ),
              const SizedBox(height: 14),
              if (_currentUser != null) ...<Widget>[
                CosmicEntrance(
                  index: 4,
                  child: OutlinedButton.icon(
                    key: const ValueKey('account_export_data_button'),
                    onPressed: _isExportingData ? null : _exportData,
                    icon: const Icon(Icons.download_outlined),
                    label: Text(
                      _isExportingData ? 'Preparing export…' : 'Export My Data',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    style: OutlinedButton.styleFrom(
                      backgroundColor: Colors.white.withValues(alpha: 0.14),
                      foregroundColor: Colors.white,
                      side: BorderSide(
                        color: AppColors.moonLavender.withValues(alpha: 0.55),
                        width: 1.2,
                      ),
                      minimumSize: const Size(double.infinity, 50),
                      shape: const StadiumBorder(),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              CosmicEntrance(
                index: 5,
                child: ElevatedButton(
                  key: const ValueKey('account_sign_out_button'),
                  onPressed: _isSigningOut ? null : _signOut,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.cardSurface,
                    foregroundColor: AppColors.destructiveRed,
                    minimumSize: const Size(double.infinity, 52),
                    shape: const StadiumBorder(),
                    elevation: 0,
                  ),
                  child: Text(
                    _isSigningOut ? 'Signing out…' : 'Sign Out',
                    style: const TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ),
              if (_currentUser != null) ...<Widget>[
                const SizedBox(height: 12),
                CosmicEntrance(
                  index: 5,
                  child: OutlinedButton(
                    key: const ValueKey('account_delete_button'),
                    onPressed: _isDeletingAccount ? null : _deleteAccount,
                    style: OutlinedButton.styleFrom(
                      backgroundColor: AppColors.destructiveRed.withValues(
                        alpha: 0.18,
                      ),
                      foregroundColor: const Color(0xFFFFD5D5),
                      side: BorderSide(
                        color: AppColors.destructiveRed.withValues(alpha: 0.78),
                        width: 1.3,
                      ),
                      minimumSize: const Size(double.infinity, 50),
                      shape: const StadiumBorder(),
                    ),
                    child: Text(
                      _isDeletingAccount
                          ? 'Deleting account…'
                          : 'Delete Account',
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );

    if (!widget.showBackground) {
      return scaffold;
    }

    return CosmicBackground(child: scaffold);
  }
}

class _AppInfoCard extends StatelessWidget {
  const _AppInfoCard({
    required this.icon,
    required this.iconBackground,
    required this.iconColor,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final Color iconBackground;
  final Color iconColor;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return CosmicCard(
      showBackPlate: false,
      borderRadius: 24,
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      child: Row(
        children: <Widget>[
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: iconBackground,
              shape: BoxShape.circle,
            ),
            child: Icon(icon, color: iconColor, size: 22),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(label, style: AppTypography.caption()),
                const SizedBox(height: 2),
                Text(value, style: AppTypography.cardTitle()),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SoundEffectsToggleCard extends StatelessWidget {
  const _SoundEffectsToggleCard({
    required this.onOpenSettings,
    required this.onToggle,
  });

  final VoidCallback onOpenSettings;
  final Future<void> Function(bool enabled) onToggle;

  @override
  Widget build(BuildContext context) {
    final OwliSoundService service = OwliSoundService.instance;
    return ListenableBuilder(
      listenable: service,
      builder: (BuildContext context, Widget? child) {
        final bool isEnabled = service.masterEnabled;
        return CosmicCard(
          key: const ValueKey('account_sound_haptics_card'),
          showBackPlate: false,
          borderRadius: 24,
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          onTap: onOpenSettings,
          child: Row(
            children: <Widget>[
              Container(
                width: 44,
                height: 44,
                decoration: const BoxDecoration(
                  color: AppColors.softLavender,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  isEnabled
                      ? Icons.volume_up_rounded
                      : Icons.volume_off_rounded,
                  color: AppColors.cosmicViolet,
                  size: 22,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text('Sound & Haptics', style: AppTypography.cardTitle()),
                    const SizedBox(height: 2),
                    Text(
                      service.summaryLabel,
                      key: const ValueKey('account_sound_haptics_summary'),
                      style: AppTypography.caption(),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 4),
              Switch.adaptive(
                key: const ValueKey('account_sound_effects_switch'),
                value: isEnabled,
                activeThumbColor: AppColors.cosmicViolet,
                activeTrackColor: AppColors.softLavender,
                onChanged: (bool next) => unawaited(onToggle(next)),
              ),
              const Icon(
                Icons.chevron_right_rounded,
                color: AppColors.mutedPlum,
                size: 22,
              ),
            ],
          ),
        );
      },
    );
  }
}
