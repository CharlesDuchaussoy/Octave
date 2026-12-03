import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../models/artist.dart';
import '../../providers/auth_provider.dart';
import '../../services/offline_service.dart';
import '../../services/player_ui_settings_service.dart';
import '../../services/recommendation_service.dart';
import '../../services/subsonic_service.dart';
import '../../services/theme_service.dart';
import '../../services/transcoding_service.dart';
import '../platform.dart';
import '../theme/octave_theme.dart';
import '../server/taste_artists.dart';
import '../widgets/appearance_controls.dart';
import 'setup_progress.dart';
import 'setup_widgets.dart';
import 'taste_artists_step.dart';

enum SetupStep {
  hello,
  color,
  mode,
  covers,
  artists,
  home,
  quality,
  offline,
  permissions,
  done,
}

/// Guided first setup, one question per screen (roadmap, section 4.6).
///
/// Each step has a recommended choice already selected, so "Continue"
/// is always safe; "Skip" leaves the current setting untouched. Theme
/// choices apply at once, the others when continuing.
class SetupFlow extends StatefulWidget {
  const SetupFlow({super.key, required this.onFinished});

  final VoidCallback onFinished;

  @override
  State<SetupFlow> createState() => _SetupFlowState();
}

class _SetupFlowState extends State<SetupFlow> {
  List<SetupStep> _steps = const [];
  int _index = 0;
  bool _ready = false;

  /// Run again from About: starts at the first step, from the current
  /// settings, and leaves no step to resume.
  bool _rerun = false;

  /// Index of the furthest step shown (see [SetupProgress.furthestStep]).
  int _furthest = 0;

  String _shape = 'rounded';
  bool _favoritePlaylistsOnHome = true;
  bool _recommendations = true;
  int _wifiBitrate = TranscodeBitrate.original;
  int _mobileBitrate = TranscodeBitrate.kbps192;
  bool _autoDownload = true;

  /// Artists to pick, from Octo; null until loaded.
  TasteArtists? _taste;

  /// Picked artists, by id; [_savedArtistIds] are the ones liked on the
  /// server, so only the difference is sent.
  final Map<String, Artist> _pickedArtists = {};
  final Set<String> _savedArtistIds = {};

  PermissionStatus? _notifications;
  PermissionStatus? _battery;

  SetupStep get _step => _steps[_index];

  @override
  void initState() {
    super.initState();
    _restore();
  }

  /// The steps for this account: server steps only with a server, the
  /// artists only when Octo suggests them, permissions only on Android.
  Future<List<SetupStep>> _stepsFor() async {
    final auth = Provider.of<AuthProvider>(context, listen: false);
    final subsonic = Provider.of<SubsonicService>(context, listen: false);
    final config = auth.config;
    final serverLibrary = config != null &&
        !config.isLocal &&
        auth.state == AuthState.authenticated;
    final tasteArtists = serverLibrary &&
        (await subsonic.openSubsonicExtensions()).contains('octoTasteArtists');
    final isAndroid = !kIsWeb && Platform.isAndroid;
    return SetupStep.values.where((step) {
      switch (step) {
        case SetupStep.artists:
          return tasteArtists;
        case SetupStep.quality:
        case SetupStep.offline:
          return serverLibrary;
        case SetupStep.permissions:
          return isAndroid;
        default:
          return true;
      }
    }).toList();
  }

  /// The first time, recommended choices are preselected. A setup closed
  /// before its end resumes at the same step, and the steps already passed
  /// show what was saved; run again from About, every step starts from
  /// the current settings.
  Future<void> _restore() async {
    final steps = await _stepsFor();
    final saved = await SetupProgress.savedStep();
    final furthest = await SetupProgress.furthestStep();
    final rerun = await SetupProgress.isDone();
    final uiSettings = PlayerUiSettingsService();
    await uiSettings.initialize();
    await OfflineService().initialize();
    if (!mounted) return;
    final recommendations =
        Provider.of<RecommendationService>(context, listen: false);
    final transcoding =
        Provider.of<TranscodingService>(context, listen: false);
    setState(() {
      _steps = steps;
      _rerun = rerun;
      final savedIndex =
          rerun ? -1 : _steps.indexWhere((s) => s.name == saved);
      if (savedIndex >= 0) _index = savedIndex;
      _furthest = rerun
          ? 0
          : [_index, _steps.indexWhere((s) => s.name == furthest)]
              .reduce((a, b) => a > b ? a : b);
      // Continue or Skip on a step left its setting saved: show that one.
      bool passed(SetupStep step) {
        final i = _steps.indexOf(step);
        return rerun || (i >= 0 && i < _furthest);
      }

      if (passed(SetupStep.covers)) _shape = uiSettings.getArtworkShape();
      if (passed(SetupStep.home)) {
        _favoritePlaylistsOnHome =
            uiSettings.getShowFavoritePlaylistsOnHome();
        _recommendations = recommendations.enabled;
      }
      if (passed(SetupStep.offline)) {
        _autoDownload = OfflineService().getAutoDownloadFavorites();
      }
      if (passed(SetupStep.quality)) {
        if (!transcoding.enabled) {
          _wifiBitrate = TranscodeBitrate.original;
          _mobileBitrate = TranscodeBitrate.original;
        } else {
          _wifiBitrate = transcoding.wifiBitrate == TranscodeBitrate.original
              ? TranscodeBitrate.original
              : TranscodeBitrate.kbps192;
          _mobileBitrate = _nearestChoice(transcoding.smartEnabled
              ? transcoding.mobileBitrate
              : transcoding.wifiBitrate);
        }
      }
      _ready = true;
    });
    _prepare(_step);
  }

  /// Maps any saved bitrate to one of the mobile choices shown.
  static int _nearestChoice(int bitrate) {
    if (bitrate == TranscodeBitrate.original) return bitrate;
    return bitrate <= TranscodeBitrate.kbps128
        ? TranscodeBitrate.kbps128
        : TranscodeBitrate.kbps192;
  }

  /// Loads what a step needs when it is shown. The summary counts the
  /// picked artists, also when they were picked before a restart.
  void _prepare(SetupStep step) {
    final needsArtists = step == SetupStep.artists ||
        (step == SetupStep.done && _steps.contains(SetupStep.artists));
    if (needsArtists && _taste == null) _loadTasteArtists();
    if (step == SetupStep.permissions) _checkPermissions();
  }

  Future<void> _loadTasteArtists() async {
    final subsonic = Provider.of<SubsonicService>(context, listen: false);
    TasteArtists taste;
    try {
      taste = await subsonic.octoGetTasteArtists();
    } catch (e) {
      debugPrint('[Setup] Could not load artists: $e');
      taste = TasteArtists.empty;
    }
    if (!mounted) return;
    setState(() {
      _taste = taste;
      // The artists liked last time start picked.
      for (final artist in taste.chosen) {
        _savedArtistIds.add(artist.id);
        _pickedArtists.putIfAbsent(artist.id, () => artist);
      }
    });
  }

  Future<List<Artist>> _searchArtists(String query) async {
    final subsonic = Provider.of<SubsonicService>(context, listen: false);
    final result = await subsonic.search(query,
        artistCount: 24, albumCount: 0, songCount: 0);
    return result.artists;
  }

  void _toggleArtist(Artist artist) {
    setState(() {
      if (_pickedArtists.remove(artist.id) == null) {
        _pickedArtists[artist.id] = artist;
      }
    });
  }

  Future<void> _checkPermissions() async {
    final notifications = await Permission.notification.status;
    final battery = await Permission.ignoreBatteryOptimizations.status;
    if (!mounted) return;
    setState(() {
      _notifications = notifications;
      _battery = battery;
    });
  }

  Future<void> _request(Permission permission) async {
    await permission.request();
    await _checkPermissions();
  }

  void _goTo(int index) {
    setState(() => _index = index);
    if (!_rerun) {
      SetupProgress.saveStep(_step.name);
      if (index > _furthest) {
        _furthest = index;
        SetupProgress.saveFurthest(_step.name);
      }
    }
    _prepare(_step);
  }

  void _skip() {
    if (_index < _steps.length - 1) _goTo(_index + 1);
  }

  void _back() {
    if (_index > 0) _goTo(_index - 1);
  }

  Future<void> _continue() async {
    await _apply(_step);
    if (!mounted) return;
    if (_index < _steps.length - 1) {
      _goTo(_index + 1);
    } else {
      await _finish();
    }
  }

  Future<void> _finish() async {
    await SetupProgress.markDone();
    widget.onFinished();
  }

  /// Saves the choices of [step]; theme steps are already applied live.
  Future<void> _apply(SetupStep step) async {
    switch (step) {
      case SetupStep.covers:
        await PlayerUiSettingsService().setArtworkShape(_shape);
      case SetupStep.artists:
        await _saveArtists();
      case SetupStep.home:
        await PlayerUiSettingsService()
            .setShowFavoritePlaylistsOnHome(_favoritePlaylistsOnHome);
        if (!mounted) return;
        await Provider.of<RecommendationService>(context, listen: false)
            .setEnabled(_recommendations);
      case SetupStep.quality:
        await _applyQuality();
      case SetupStep.offline:
        await OfflineService().initialize();
        await OfflineService().setAutoDownloadFavorites(_autoDownload);
      default:
        break;
    }
  }

  /// A heart on an artist is Octo's taste signal: it weights the mixes and
  /// radios, and Octo keeps it itself for an artist outside the library.
  Future<void> _saveArtists() async {
    final subsonic = Provider.of<SubsonicService>(context, listen: false);
    final picked = _pickedArtists.keys.toSet();
    for (final id in picked.difference(_savedArtistIds)) {
      try {
        await subsonic.star(artistId: id);
        _savedArtistIds.add(id);
      } catch (e) {
        debugPrint('[Setup] Could not like artist $id: $e');
      }
    }
    for (final id in _savedArtistIds.difference(picked)) {
      try {
        await subsonic.unstar(artistId: id);
        _savedArtistIds.remove(id);
      } catch (e) {
        debugPrint('[Setup] Could not unlike artist $id: $e');
      }
    }
  }

  Future<void> _applyQuality() async {
    final transcoding =
        Provider.of<TranscodingService>(context, listen: false);
    final transcode = _wifiBitrate != TranscodeBitrate.original ||
        _mobileBitrate != TranscodeBitrate.original;
    await transcoding.setWifiBitrate(_wifiBitrate);
    await transcoding.setMobileBitrate(_mobileBitrate);
    if (transcode) await transcoding.setFormat(TranscodeFormat.mp3);
    await transcoding.setSmartEnabled(transcode);
    await transcoding.setEnabled(transcode);
  }

  double get _progress => (_index + 1) / _steps.length;

  @override
  Widget build(BuildContext context) {
    if (!_ready) {
      return Scaffold(backgroundColor: context.octave.background);
    }
    return PopScope(
      canPop: _index == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 220),
        switchInCurve: Curves.easeOut,
        switchOutCurve: Curves.easeIn,
        transitionBuilder: (child, animation) => FadeTransition(
          opacity: animation,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0.04, 0),
              end: Offset.zero,
            ).animate(animation),
            child: child,
          ),
        ),
        child: KeyedSubtree(
          key: ValueKey(_step),
          child: _buildStep(context),
        ),
      ),
    );
  }

  Widget _buildStep(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final isFirst = _index == 0;
    final isLast = _index == _steps.length - 1;

    SetupScaffold page({
      required String title,
      String? body,
      Widget? child,
      String? primaryLabel,
      bool skippable = true,
    }) =>
        SetupScaffold(
          title: title,
          body: body,
          progress: isFirst ? null : _progress,
          progressLabel: l10n.setupStepOf(_index + 1, _steps.length),
          onBack: isFirst ? null : _back,
          onSkip: skippable && !isFirst && !isLast ? _skip : null,
          primaryLabel: primaryLabel ?? l10n.setupContinue,
          onPrimary: _continue,
          child: child,
        );

    switch (_step) {
      case SetupStep.hello:
        final config = Provider.of<AuthProvider>(context, listen: false).config;
        final name = config == null || config.isLocal
            ? ''
            : _capitalize(config.username);
        return SetupScaffold(
          title: l10n.setupHelloTitle(name).trim(),
          body: l10n.setupHelloBody,
          primaryLabel: l10n.setupHelloStart,
          onPrimary: _continue,
          secondaryLabel: l10n.setupSkipAll,
          onSecondary: _finish,
        );

      case SetupStep.color:
        final theme = Provider.of<ThemeService>(context);
        return page(
          title: l10n.setupColorTitle,
          body: l10n.setupColorBody,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SetupThemePreview(),
              const SizedBox(height: 24),
              OctaveColorSwatches(
                selected: theme.accentColor,
                size: 40,
                onChanged: theme.setAccentColor,
              ),
            ],
          ),
        );

      case SetupStep.mode:
        final theme = Provider.of<ThemeService>(context);
        return page(
          title: l10n.setupModeTitle,
          body: l10n.setupModeBody,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SetupThemePreview(),
              const SizedBox(height: 24),
              for (final mode in ThemeMode.values)
                SetupChoiceTile(
                  title: _modeName(l10n, mode),
                  icon: _modeIcon(mode),
                  recommended: mode == ThemeMode.system,
                  selected: theme.themeMode == mode,
                  onTap: () => theme.setThemeMode(mode),
                ),
              const SizedBox(height: 6),
              SetupSwitchTile(
                title: l10n.pureBlackLabel,
                subtitle: l10n.pureBlackSubtitle,
                value: theme.pureBlack,
                onChanged: theme.setPureBlack,
              ),
              const SizedBox(height: 12),
              SetupSectionLabel(l10n.colorIntensityLabel),
              OctaveIntensitySlider(
                value: theme.intensity,
                onChanged: theme.setIntensity,
              ),
            ],
          ),
        );

      case SetupStep.covers:
        return page(
          title: l10n.setupStyleTitle,
          body: l10n.setupStyleBody,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final shape in const ['rounded', 'square', 'circle'])
                SetupChoiceTile(
                  title: _shapeName(l10n, shape),
                  leading: _ShapeSample(shape: shape),
                  recommended: shape == 'rounded',
                  selected: _shape == shape,
                  onTap: () => setState(() => _shape = shape),
                ),
            ],
          ),
        );

      case SetupStep.artists:
        return page(
          title: l10n.setupArtistsTitle,
          body: l10n.setupArtistsBody,
          primaryLabel: _pickedArtists.isEmpty
              ? l10n.setupContinue
              : l10n.setupArtistsContinue(_pickedArtists.length),
          child: TasteArtistsStep(
            suggestions: _taste,
            search: _searchArtists,
            selected: _pickedArtists,
            onToggle: _toggleArtist,
          ),
        );

      case SetupStep.home:
        return page(
          title: l10n.setupHomeTitle,
          body: l10n.setupHomeBody,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SetupSwitchTile(
                title: l10n.setupHomeFavoritePlaylists,
                subtitle: l10n.setupHomeFavoritePlaylistsDesc,
                value: _favoritePlaylistsOnHome,
                onChanged: (v) => setState(() => _favoritePlaylistsOnHome = v),
              ),
              SetupSwitchTile(
                title: l10n.setupHomeRecommendations,
                subtitle: l10n.setupHomeRecommendationsDesc,
                value: _recommendations,
                onChanged: (v) => setState(() => _recommendations = v),
              ),
            ],
          ),
        );

      case SetupStep.quality:
        return page(
          title: l10n.setupQualityTitle,
          body: l10n.setupQualityBody,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // A computer has one quality: no Wi-Fi or mobile data groups.
              if (hasMobileData) SetupSectionLabel(l10n.setupQualityWifi),
              for (final bitrate in const [
                TranscodeBitrate.original,
                TranscodeBitrate.kbps192,
              ])
                _qualityTile(l10n, bitrate,
                    selected: _wifiBitrate == bitrate,
                    recommended: bitrate == TranscodeBitrate.original,
                    onTap: () => setState(() => _wifiBitrate = bitrate)),
              if (hasMobileData) ...[
                const SizedBox(height: 14),
                SetupSectionLabel(l10n.setupQualityMobile),
                for (final bitrate in const [
                  TranscodeBitrate.kbps128,
                  TranscodeBitrate.kbps192,
                  TranscodeBitrate.original,
                ])
                  _qualityTile(l10n, bitrate,
                      selected: _mobileBitrate == bitrate,
                      recommended: bitrate == TranscodeBitrate.kbps192,
                      onTap: () => setState(() => _mobileBitrate = bitrate)),
              ],
            ],
          ),
        );

      case SetupStep.offline:
        return page(
          title: l10n.setupOfflineTitle,
          body: l10n.setupOfflineBody,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SetupChoiceTile(
                title: l10n.setupOfflineYes,
                subtitle: l10n.setupOfflineYesDesc,
                icon: Icons.download_for_offline_outlined,
                recommended: true,
                selected: _autoDownload,
                onTap: () => setState(() => _autoDownload = true),
              ),
              SetupChoiceTile(
                title: l10n.setupOfflineNo,
                subtitle: l10n.setupOfflineNoDesc,
                icon: Icons.touch_app_outlined,
                selected: !_autoDownload,
                onTap: () => setState(() => _autoDownload = false),
              ),
            ],
          ),
        );

      case SetupStep.permissions:
        return page(
          title: l10n.setupPermissionsTitle,
          body: l10n.setupPermissionsBody,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _PermissionTile(
                icon: Icons.notifications_none_rounded,
                title: l10n.setupPermNotifications,
                subtitle: l10n.setupPermNotificationsDesc,
                status: _notifications,
                onRequest: () => _request(Permission.notification),
              ),
              _PermissionTile(
                icon: Icons.battery_charging_full_rounded,
                title: l10n.setupPermBattery,
                subtitle: l10n.setupPermBatteryDesc,
                status: _battery,
                onRequest: () => _request(Permission.ignoreBatteryOptimizations),
              ),
            ],
          ),
        );

      case SetupStep.done:
        return page(
          title: l10n.setupDoneTitle,
          body: l10n.setupDoneBody,
          primaryLabel: l10n.setupDoneStart,
          skippable: false,
          child: _buildSummary(context, l10n),
        );
    }
  }

  Widget _buildSummary(BuildContext context, AppLocalizations l10n) {
    final colors = context.octave;
    final theme = Provider.of<ThemeService>(context);
    final rows = <(String, String)>[
      (l10n.setupSummaryColor, accentColorName(l10n, theme.accentColor)),
      (
        l10n.setupSummaryMode,
        theme.pureBlack && theme.themeMode != ThemeMode.light
            ? '${_modeName(l10n, theme.themeMode)} · ${l10n.pureBlackLabel}'
            : _modeName(l10n, theme.themeMode),
      ),
      (l10n.setupSummaryCovers, _shapeName(l10n, _shape)),
      if (_steps.contains(SetupStep.artists))
        (l10n.setupSummaryArtists, '${_savedArtistIds.length}'),
      if (_steps.contains(SetupStep.quality)) ...[
        (
          hasMobileData ? l10n.setupSummaryWifi : l10n.setupQualityTitle,
          _qualityName(l10n, _wifiBitrate),
        ),
        if (hasMobileData)
          (l10n.setupSummaryMobile, _qualityName(l10n, _mobileBitrate)),
      ],
      if (_steps.contains(SetupStep.offline))
        (
          l10n.setupSummaryOffline,
          _autoDownload ? l10n.setupYes : l10n.setupNo,
        ),
    ];
    return Container(
      decoration: BoxDecoration(
        color: colors.surface1,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: colors.separator),
      ),
      child: Column(
        children: [
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0) Divider(height: 1, indent: 16, color: colors.separator),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                children: [
                  Expanded(
                    child: Text(rows[i].$1,
                        style: TextStyle(fontSize: 15, color: colors.text2)),
                  ),
                  const SizedBox(width: 12),
                  Flexible(
                    child: Text(
                      rows[i].$2,
                      textAlign: TextAlign.end,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: colors.text1,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _qualityTile(
    AppLocalizations l10n,
    int bitrate, {
    required bool selected,
    required bool recommended,
    required VoidCallback onTap,
  }) {
    final subtitle = switch (bitrate) {
      TranscodeBitrate.original => l10n.setupQualityBestDesc,
      TranscodeBitrate.kbps128 => l10n.setupQualitySaverDesc,
      _ => l10n.setupQualityBalancedDesc,
    };
    return SetupChoiceTile(
      title: _qualityName(l10n, bitrate),
      subtitle: subtitle,
      recommended: recommended,
      selected: selected,
      onTap: onTap,
    );
  }

  static String _capitalize(String s) =>
      s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

  static String _qualityName(AppLocalizations l10n, int bitrate) =>
      switch (bitrate) {
        TranscodeBitrate.original => l10n.setupQualityBest,
        TranscodeBitrate.kbps128 => l10n.setupQualitySaver,
        _ => l10n.setupQualityBalanced,
      };

  static String _modeName(AppLocalizations l10n, ThemeMode mode) =>
      switch (mode) {
        ThemeMode.system => l10n.setupModeAuto,
        ThemeMode.light => l10n.setupModeLight,
        ThemeMode.dark => l10n.setupModeDark,
      };

  static IconData _modeIcon(ThemeMode mode) => switch (mode) {
        ThemeMode.system => Icons.brightness_auto_outlined,
        ThemeMode.light => Icons.light_mode_outlined,
        ThemeMode.dark => Icons.dark_mode_outlined,
      };

  static String _shapeName(AppLocalizations l10n, String shape) =>
      switch (shape) {
        'square' => l10n.setupStyleSquare,
        'circle' => l10n.setupStyleCircle,
        _ => l10n.setupStyleRounded,
      };
}

class _ShapeSample extends StatelessWidget {
  const _ShapeSample({required this.shape});

  final String shape;

  @override
  Widget build(BuildContext context) {
    final radius = switch (shape) {
      'square' => 0.0,
      'circle' => 20.0,
      _ => 8.0,
    };
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: context.octave.accentSoft,
        borderRadius: BorderRadius.circular(radius),
      ),
      child: Icon(Icons.music_note_rounded,
          size: 18, color: context.octave.onAccentSoft),
    );
  }
}

class _PermissionTile extends StatelessWidget {
  const _PermissionTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.status,
    required this.onRequest,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final PermissionStatus? status;
  final VoidCallback onRequest;

  @override
  Widget build(BuildContext context) {
    final colors = context.octave;
    final l10n = AppLocalizations.of(context)!;
    final granted = status?.isGranted ?? false;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
        decoration: BoxDecoration(
          color: colors.surface1,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: colors.separator),
        ),
        child: Row(
          children: [
            Icon(icon, size: 22, color: colors.text2),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: colors.text1,
                      )),
                  const SizedBox(height: 3),
                  Text(subtitle,
                      style: TextStyle(fontSize: 13, color: colors.text2)),
                ],
              ),
            ),
            const SizedBox(width: 12),
            if (granted)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.check_rounded, size: 18, color: colors.success),
                  const SizedBox(width: 4),
                  Text(l10n.setupPermGranted,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: colors.success,
                      )),
                ],
              )
            else
              OutlinedButton(
                onPressed: status == null ? null : onRequest,
                child: Text(l10n.setupPermAllow),
              ),
          ],
        ),
      ),
    );
  }
}
