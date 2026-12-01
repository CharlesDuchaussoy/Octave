import 'package:flutter/material.dart' hide RepeatMode;
import 'package:provider/provider.dart';
import 'package:musly/l10n/app_localizations.dart';
import 'package:musly/models/song.dart';
import 'package:musly/models/radio_station.dart';
import 'package:musly/providers/player_provider.dart';
import 'package:musly/widgets/common/album_artwork.dart';
import 'package:musly/widgets/common/multi_artist_widget.dart';
import 'package:musly/utils/navigation_helper.dart';
import 'package:musly/screens/connect/connect_devices_modal.dart';
import 'package:musly/widgets/modals/song_options_modal.dart';
import 'package:musly/octave/widgets/focusable_tap.dart';
import 'package:musly/octave/theme/octave_theme.dart';

class DesktopPlayerBar extends StatefulWidget {
  final GlobalKey<NavigatorState>? navigatorKey;

  const DesktopPlayerBar({super.key, this.navigatorKey});

  @override
  State<DesktopPlayerBar> createState() => _DesktopPlayerBarState();
}

class _DesktopPlayerBarState extends State<DesktopPlayerBar> {
  @override
  Widget build(BuildContext context) {
    return Selector<PlayerProvider, (Song?, RadioStation?, bool)>(
      selector: (_, p) =>
          (p.currentSong, p.currentRadioStation, p.isPlayingRadio),
      builder: (context, data, _) {
        final (currentSong, radioStation, isPlayingRadio) = data;

        if (isPlayingRadio && radioStation != null) {
          return _buildRadioBar(context, radioStation);
        }

        if (currentSong == null) return const SizedBox.shrink();

        return _buildSongBar(context, currentSong);
      },
    );
  }

  Widget _buildRadioBar(BuildContext context, RadioStation station) {
    return Container(
      height: 90,
      padding: const EdgeInsets.symmetric(horizontal: 24),
      decoration: BoxDecoration(
        color: context.octave.surface1,
        border: Border(top: BorderSide(color: context.octave.separator, width: 1)),
      ),
      child: Row(
        children: [
          Expanded(
            flex: 3,
            child: FocusableTap(
              borderRadius: BorderRadius.circular(8),
                    child: Row(
                      children: [
                        Container(
                          width: 56,
                          height: 56,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(8),
                            gradient: const LinearGradient(
                              colors: [Color(0xFF1565C0), Color(0xFF42A5F5)],
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                            ),
                          ),
                          child: const Icon(Icons.radio_rounded,
                              color: Colors.white, size: 28),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                station.name,
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w500,
                                  color: Colors.white,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 4),
                              Row(
                                children: [
                                  Container(
                                    width: 7,
                                    height: 7,
                                    decoration: BoxDecoration(
                                      color: context.octave.accent,
                                      shape: BoxShape.circle,
                                      boxShadow: [
                                        BoxShadow(
                                          color: context.octave.accent
                                              .withValues(alpha: 0.5),
                                          blurRadius: 4,
                                        )
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    AppLocalizations.of(context)!.liveLabel,
                                    style: TextStyle(
                                      color: context.octave.text2,
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: 1.0,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
          Expanded(
            flex: 4,
            child: Selector<PlayerProvider, bool>(
              selector: (_, p) => p.isPlaying,
              builder: (context, isPlaying, _) {
                final provider = context.read<PlayerProvider>();
                return Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _PlayPauseCircle(
                      isPlaying: isPlaying,
                      onTap: provider.togglePlayPause,
                    ),
                    const SizedBox(width: 16),
                    FocusableTap(
                      onTap: provider.stop,
                      borderRadius: BorderRadius.circular(20),
                      padding: const EdgeInsets.all(8),
                      child: Icon(
                        Icons.stop_rounded,
                        size: 22,
                        color: context.octave.text2,
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
          Expanded(
            flex: 3,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.end,
                children: const [_VolumeControl()],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSongBar(BuildContext context, Song currentSong) {
    return Container(
      height: 90,
      padding: const EdgeInsets.symmetric(horizontal: 24),
      decoration: BoxDecoration(
        color: context.octave.surface1,
        border: Border(
          top: BorderSide(
            color: context.octave.surface3,
            width: 1,
          ),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            flex: 3,
            child: Row(
              children: [
                Expanded(
                  child: FocusableTap(
                    borderRadius: BorderRadius.circular(8),
                    child: Row(
                      children: [
                        AlbumArtwork(
                          coverArt: currentSong.coverArt,
                          size: 56,
                          borderRadius: 8,
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                currentSong.title,
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w500,
                                  color: context.octave.text1,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 3),
                              if (currentSong.artist != null ||
                                  currentSong.artistParticipants != null)
                                MultiArtistWidget(
                                  artists: currentSong.artistParticipants,
                                  artistFallback: currentSong.artist,
                                  artistIdFallback: currentSong.artistId,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: context.octave.text2,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Selector<PlayerProvider, bool>(
                  selector: (_, p) => p.currentSong?.starred == true,
                  builder: (context, isStarred, _) {
                    return IconButton(
                      icon: Icon(
                        isStarred
                            ? Icons.favorite_rounded
                            : Icons.favorite_border_rounded,
                        size: 18,
                        color: isStarred
                            ? context.octave.accent
                            : context.octave.text3,
                      ),
                      onPressed: () {
                        Provider.of<PlayerProvider>(context, listen: false)
                            .toggleFavorite();
                      },
                      tooltip: isStarred
                          ? AppLocalizations.of(context)!.removeFromFavorites
                          : AppLocalizations.of(context)!.addToFavorites,
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.all(6),
                      constraints: const BoxConstraints(),
                      hoverColor: Colors.white.withValues(alpha: 0.1),
                    );
                  },
                ),
                IconButton(
                  icon: Icon(
                    Icons.playlist_add_rounded,
                    size: 20,
                    color: context.octave.text3,
                  ),
                  onPressed: () {
                    SongOptionsModal.showPlaylistPicker(context, currentSong);
                  },
                  tooltip: AppLocalizations.of(context)!.addToPlaylist,
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.all(6),
                  constraints: const BoxConstraints(),
                  hoverColor: Colors.white.withValues(alpha: 0.1),
                ),
                IconButton(
                  icon: Icon(
                    Icons.more_horiz,
                    size: 18,
                    color: context.octave.text3,
                  ),
                  onPressed: () {
                    SongOptionsModal.show(context, currentSong);
                  },
                  tooltip: AppLocalizations.of(context)!.moreOptions,
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.all(6),
                  constraints: const BoxConstraints(),
                  hoverColor: Colors.white.withValues(alpha: 0.1),
                ),
              ],
            ),
          ),
          Expanded(
            flex: 5,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: const [
                _PlayerControls(),
                SizedBox(height: 6),
                _ProgressBar(),
              ],
            ),
          ),
          Expanded(
            flex: 3,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  ValueListenableBuilder<bool>(
                    valueListenable: NavigationHelper.isDesktopLyricsOpen,
                    builder: (context, isLyricsOpen, _) {
                      return IconButton(
                        icon: Icon(
                          Icons.mic_rounded,
                          size: 18,
                          color: isLyricsOpen
                              ? context.octave.accent
                              : context.octave.text3,
                        ),
                        tooltip: AppLocalizations.of(context)!.lyrics,
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.all(6),
                        constraints: const BoxConstraints(),
                        hoverColor: Colors.white.withValues(alpha: 0.1),
                        onPressed: NavigationHelper.toggleDesktopLyrics,
                      );
                    },
                  ),
                  const SizedBox(width: 4),
                  ValueListenableBuilder<bool>(
                    valueListenable: NavigationHelper.isDesktopQueueOpen,
                    builder: (context, isQueueOpen, _) {
                      return IconButton(
                        icon: Icon(
                          Icons.queue_music_rounded,
                          size: 18,
                          color: isQueueOpen
                              ? context.octave.accent
                              : context.octave.text3,
                        ),
                        tooltip: isQueueOpen
                            ? AppLocalizations.of(context)!.hideQueue
                            : AppLocalizations.of(context)!.queue,
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.all(6),
                        constraints: const BoxConstraints(),
                        hoverColor: Colors.white.withValues(alpha: 0.1),
                        onPressed: NavigationHelper.toggleDesktopQueue,
                      );
                    },
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    icon: Icon(
                      Icons.devices_other_rounded,
                      size: 18,
                      color: context.octave.text3,
                    ),
                    tooltip: AppLocalizations.of(context)!.connectToDevice,
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.all(6),
                    constraints: const BoxConstraints(),
                    hoverColor: Colors.white.withValues(alpha: 0.1),
                    onPressed: () => ConnectDevicesModal.show(context),
                  ),
                  const SizedBox(width: 8),
                  const _VolumeControl(),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PlayPauseCircle extends StatefulWidget {
  final bool isPlaying;
  final VoidCallback onTap;

  const _PlayPauseCircle({required this.isPlaying, required this.onTap});

  @override
  State<_PlayPauseCircle> createState() => _PlayPauseCircleState();
}

class _PlayPauseCircleState extends State<_PlayPauseCircle> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    return FocusableTap(
      onTap: widget.onTap,
      borderRadius: BorderRadius.circular(20),
      child: MouseRegion(
        onEnter: (_) => setState(() => _isHovered = true),
        onExit: (_) => setState(() => _isHovered = false),
        child: AnimatedScale(
          scale: _isHovered ? 1.05 : 1.0,
          duration: const Duration(milliseconds: 150),
          child: Container(
            width: 40,
            height: 40,
            decoration: const BoxDecoration(
              color: Colors.white,
              shape: BoxShape.circle,
            ),
            child: Icon(
              widget.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
              size: 20,
              color: Colors.black,
            ),
          ),
        ),
      ),
    );
  }
}

class _PlayerControls extends StatelessWidget {
  const _PlayerControls();

  @override
  Widget build(BuildContext context) {
    return Selector<PlayerProvider, (bool, bool, bool, bool, RepeatMode)>(
      selector: (_, p) => (
        p.isPlaying,
        p.shuffleEnabled,
        p.hasPrevious,
        p.hasNext,
        p.repeatMode,
      ),
      builder: (context, data, _) {
        final (isPlaying, shuffleEnabled, hasPrevious, hasNext, repeatMode) =
            data;
        final provider = context.read<PlayerProvider>();

        return Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            FocusableTap(
              onTap: provider.toggleShuffle,
              borderRadius: BorderRadius.circular(20),
              padding: const EdgeInsets.all(8),
              child: Icon(
                Icons.shuffle_rounded,
                size: 18,
                color: shuffleEnabled
                    ? context.octave.accent
                    : context.octave.text2,
              ),
            ),
            const SizedBox(width: 8),
            FocusableTap(
              onTap: hasPrevious ? provider.skipPrevious : null,
              borderRadius: BorderRadius.circular(20),
              padding: const EdgeInsets.all(8),
              child: Icon(
                Icons.skip_previous_rounded,
                size: 22,
                color: hasPrevious
                    ? Colors.white.withValues(alpha: 0.6)
                    : Colors.white.withValues(alpha: 0.2),
              ),
            ),
            const SizedBox(width: 12),
            _PlayPauseCircle(
              isPlaying: isPlaying,
              onTap: provider.togglePlayPause,
            ),
            const SizedBox(width: 12),
            FocusableTap(
              onTap: hasNext ? provider.skipNext : null,
              borderRadius: BorderRadius.circular(20),
              padding: const EdgeInsets.all(8),
              child: Icon(
                Icons.skip_next_rounded,
                size: 22,
                color: hasNext
                    ? Colors.white.withValues(alpha: 0.6)
                    : Colors.white.withValues(alpha: 0.2),
              ),
            ),
            const SizedBox(width: 8),
            FocusableTap(
              onTap: provider.toggleRepeat,
              borderRadius: BorderRadius.circular(20),
              padding: const EdgeInsets.all(8),
              child: Icon(
                repeatMode == RepeatMode.one
                    ? Icons.repeat_one_rounded
                    : Icons.repeat_rounded,
                size: 18,
                color: repeatMode != RepeatMode.off
                    ? context.octave.accent
                    : context.octave.text2,
              ),
            ),
          ],
        );
      },
    );
  }
}

class _ProgressBar extends StatefulWidget {
  const _ProgressBar();

  @override
  State<_ProgressBar> createState() => _ProgressBarState();
}

class _ProgressBarState extends State<_ProgressBar> {
  /// Where the thumb is dragged to: the song only moves once released.
  double? _dragged;

  String _formatDuration(Duration duration) {
    String twoDigits(int n) => n.toString().padLeft(2, '0');
    final seconds = twoDigits(duration.inSeconds.remainder(60));
    if (duration.inHours > 0) {
      final minutes = twoDigits(duration.inMinutes.remainder(60));
      return '${duration.inHours}:$minutes:$seconds';
    }
    return '${duration.inMinutes}:$seconds';
  }

  @override
  Widget build(BuildContext context) {
    final timeStyle = TextStyle(
      fontSize: 11,
      color: context.octave.text2,
      fontFamily: 'Inter',
    );

    return Selector<PlayerProvider, (Duration, String?)>(
      // The song too: a paused player sends no position when it changes.
      selector: (_, p) => (p.duration, p.currentSong?.id),
      builder: (context, data, _) {
        final duration = data.$1;
        final provider = context.read<PlayerProvider>();
        final max = duration.inMilliseconds.toDouble();

        return ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: StreamBuilder<Duration>(
            stream: provider.positionStream,
            builder: (context, _) {
              final value = (_dragged ??
                      provider.position.inMilliseconds.toDouble())
                  .clamp(0.0, max);
              return Row(
                children: [
                  SizedBox(
                    width: 44,
                    child: Text(
                      _formatDuration(Duration(milliseconds: value.round())),
                      style: timeStyle,
                      textAlign: TextAlign.right,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: SizedBox(
                      height: 16,
                      child: SliderTheme(
                        data: SliderThemeData(
                          trackHeight: 3.5,
                          thumbShape: const RoundSliderThumbShape(
                            enabledThumbRadius: 5,
                          ),
                          overlayShape: const RoundSliderOverlayShape(
                            overlayRadius: 12,
                          ),
                          activeTrackColor: Colors.white,
                          inactiveTrackColor: context.octave.progressTrack,
                          thumbColor: Colors.white,
                          overlayColor: Colors.white.withValues(alpha: 0.15),
                        ),
                        child: Slider(
                          value: value,
                          min: 0.0,
                          max: max,
                          onChanged: (value) =>
                              setState(() => _dragged = value),
                          onChangeEnd: (value) {
                            setState(() => _dragged = null);
                            provider.seek(
                                Duration(milliseconds: value.round()));
                          },
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 44,
                    child: Text(
                      _formatDuration(duration),
                      style: timeStyle,
                      textAlign: TextAlign.left,
                    ),
                  ),
                ],
              );
            },
          ),
        );
      },
    );
  }
}

class _VolumeControl extends StatelessWidget {
  const _VolumeControl();

  @override
  Widget build(BuildContext context) {
    return Selector<PlayerProvider, double>(
      selector: (_, p) => p.volume,
      builder: (context, volume, _) {
        final isMuted = volume == 0;
        final provider = context.read<PlayerProvider>();

        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              icon: Icon(
                isMuted
                    ? Icons.volume_off_rounded
                    : volume < 0.5
                        ? Icons.volume_down_rounded
                        : Icons.volume_up_rounded,
                size: 18,
                color: context.octave.text3,
              ),
              onPressed: provider.toggleMute,
              tooltip: isMuted ? AppLocalizations.of(context)!.unmute : AppLocalizations.of(context)!.mute,
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.all(6),
              constraints: const BoxConstraints(),
              hoverColor: Colors.white.withValues(alpha: 0.1),
            ),
            const SizedBox(width: 4),
            SizedBox(
              width: 100,
              child: SliderTheme(
                data: SliderThemeData(
                  trackHeight: 3.5,
                  thumbShape: const RoundSliderThumbShape(
                    enabledThumbRadius: 4.5,
                  ),
                  overlayShape: const RoundSliderOverlayShape(
                    overlayRadius: 10,
                  ),
                  activeTrackColor: Colors.white,
                  inactiveTrackColor: context.octave.progressTrack,
                  thumbColor: Colors.white,
                  overlayColor: Colors.white.withValues(alpha: 0.15),
                ),
                child: Slider(
                  value: volume,
                  onChanged: (value) => provider.setVolume(value),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
