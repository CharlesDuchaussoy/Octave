import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';
import '../models/models.dart';
import 'storage_service.dart';
import 'lrclib_service.dart';
import '../octave/server/library_actions.dart';
import '../octave/server/taste_artists.dart';
import '../octave/server/queue_handoff.dart';
import '../octave/server/server_address.dart';

class PingResult {
  final bool success;
  final String? error;
  final String? serverType;
  final String? serverVersion;

  PingResult({
    required this.success,
    this.error,
    this.serverType,
    this.serverVersion,
  });
}

class SubsonicService {
  Dio _dio;
  ServerConfig? _config;

  // Octo applies its Musly-specific settings (timed lyrics, library-only
  // albums) to this client name. Keep it until Octo recognizes Octave.
  // Octo attaches its options (synced lyrics, albums limited to the
  // account's library) to clients named Octave or Musly.
  static const String _clientName = 'Octave';
  static const String _apiVersion = '1.16.1';

  SubsonicService() : _dio = Dio() {
    _dio.options.connectTimeout = const Duration(seconds: 30);
    _dio.options.receiveTimeout = const Duration(seconds: 30);
    _addLogInterceptor(_dio);
  }

  static String _sanitizeUrl(String url) {
    try {
      final uri = Uri.parse(url);
      final q = Map<String, String>.from(uri.queryParameters);
      for (final key in const [
        'p',
        't',
        's',
        'password',
        'api_key',
        'token',
        'apiToken',
        'apiKey',
        'auth'
      ]) {
        if (q.containsKey(key)) q[key] = '***';
      }
      return uri.replace(queryParameters: q).toString();
    } catch (_) {
      return url;
    }
  }

  void _addLogInterceptor(Dio dio) {
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          options.extra['_logSw'] = Stopwatch()..start();
          final safe = _sanitizeUrl(options.uri.toString());
          debugPrint('[Musly] → ${options.method} $safe');
          handler.next(options);
        },
        onResponse: (response, handler) {
          final sw = response.requestOptions.extra['_logSw'] as Stopwatch?;
          sw?.stop();
          final ms = sw?.elapsedMilliseconds ?? 0;
          final safe = _sanitizeUrl(response.requestOptions.uri.toString());
          debugPrint('[Musly] ← ${response.statusCode} $safe (${ms}ms)');
          handler.next(response);
        },
        onError: (e, handler) {
          final sw = e.requestOptions.extra['_logSw'] as Stopwatch?;
          sw?.stop();
          final ms = sw?.elapsedMilliseconds ?? 0;
          final safe = _sanitizeUrl(e.requestOptions.uri.toString());
          debugPrint('[Musly] ✗ ${e.type.name} $safe (${ms}ms) — ${e.message}');
          if (e.error != null) debugPrint('[Musly]   cause: ${e.error}');
          handler.next(e);
        },
      ),
    );
  }

  /// Completes once the saved server, if any, is set up. Playback started
  /// by the car can come before that.
  Future<void> startup = Future.value();

  ServerAddress? _address;
  String get activeBaseUrl =>
      _address?.current ?? _config?.normalizedUrl ?? '';

  /// Called when the server is reached at another address: songs already
  /// loaded use the old one.
  void Function()? onAddressChanged;

  Future<void> configure(ServerConfig config) async {
    _config = config;
    _address?.dispose();
    _address = null;
    await _configureCertificateValidation(
      config.allowSelfSignedCertificates,
      customCertPath: config.customCertificatePath,
      clientCertPath: config.clientCertificatePath,
      clientCertPassword: config.clientCertificatePassword,
    );

    final home = config.normalizedLanUrl;
    if (home != null) {
      final address = ServerAddress(
        everywhere: config.normalizedUrl,
        home: home,
        homeAnswers: () => _answersAt(home),
        onChanged: () => onAddressChanged?.call(),
      );
      _address = address;
      await address.start();
      // Another server was chosen meanwhile.
      if (_address != address) return;
    }

    _clientSalt = await StorageService().getOrCreateSubsonicSalt();
    _stableAuthParams = null;
  }

  /// Asks without the account: on another network, something else may be
  /// at [baseUrl]. A Subsonic server answers, if only to say that the
  /// account is missing.
  Future<bool> _answersAt(String baseUrl) async {
    final response = await _dio.get<String>(
      '$baseUrl/rest/ping?v=$_apiVersion&c=$_clientName&f=json',
      options: Options(
        responseType: ResponseType.plain,
        validateStatus: (_) => true,
      ),
    );
    return response.data?.contains('subsonic-response') ?? false;
  }

  Future<String> resolveStreamUrlAsync(Song song) async {
    return getStreamUrl(song.id);
  }

  Future<void> _configureCertificateValidation(
    bool allowSelfSigned, {
    String? customCertPath,
    String? clientCertPath,
    String? clientCertPassword,
  }) async {
    _dio = Dio();
    _dio.options.connectTimeout = const Duration(seconds: 30);
    _dio.options.receiveTimeout = const Duration(seconds: 30);
    _addLogInterceptor(_dio);

    final hasCustomServerCert =
        customCertPath != null && customCertPath.isNotEmpty;
    final hasClientCert = clientCertPath != null && clientCertPath.isNotEmpty;

    if (hasCustomServerCert || allowSelfSigned || hasClientCert) {
      Uint8List? customServerCertBytes;
      Uint8List? clientCertBytes;

      if (hasCustomServerCert) {
        try {
          final file = File(customCertPath);
          if (await file.exists()) {
            customServerCertBytes = await file.readAsBytes();
          }
        } catch (e) {
          debugPrint('Failed to load custom server certificate: $e');
        }
      }

      if (hasClientCert) {
        try {
          final file = File(clientCertPath);
          if (await file.exists()) {
            clientCertBytes = await file.readAsBytes();
          }
        } catch (e) {
          debugPrint('Failed to load client certificate: $e');
        }
      }

      String? targetHost;
      try {
        if (_config != null && _config!.serverUrl.isNotEmpty) {
          targetHost = Uri.tryParse(_config!.normalizedUrl)?.host;
        }
      } catch (_) {}

      HttpClient createClient() {
        HttpClient buildClient(SecurityContext? context) {
          return HttpOverrides.runWithHttpOverrides(() {
            final client =
                (context != null) ? HttpClient(context: context) : HttpClient();
            client.connectionTimeout = const Duration(seconds: 15);
            client.idleTimeout = const Duration(seconds: 15);
            if (allowSelfSigned) {
              client.badCertificateCallback = (cert, host, port) {
                if (targetHost != null &&
                    targetHost.isNotEmpty &&
                    host.toLowerCase() == targetHost.toLowerCase()) {
                  return true;
                }
                return false;
              };
            }
            return client;
          }, _RealHttpOverrides());
        }

        try {
          SecurityContext? context;
          try {
            context = SecurityContext(withTrustedRoots: true);
          } catch (_) {
            try {
              context = SecurityContext.defaultContext;
            } catch (_) {
              context = null;
            }
          }

          if (context != null) {
            if (hasCustomServerCert && customServerCertBytes != null) {
              try {
                context.setTrustedCertificatesBytes(customServerCertBytes);
              } catch (e) {
                debugPrint('Failed to set trusted server certificates: $e');
              }
            }

            if (hasClientCert && clientCertBytes != null) {
              final password =
                  (clientCertPassword != null && clientCertPassword.isNotEmpty)
                      ? clientCertPassword
                      : null;
              try {
                context.useCertificateChainBytes(clientCertBytes,
                    password: password);
              } catch (e) {
                debugPrint('Failed to use client certificate chain: $e');
              }
              try {
                context.usePrivateKeyBytes(clientCertBytes, password: password);
              } catch (e) {
                debugPrint('Failed to use client private key: $e');
              }
            }
          }

          return buildClient(context);
        } catch (e) {
          debugPrint('Failed to configure TLS: $e');
          return buildClient(null);
        }
      }

      HttpOverrides.global = _TlsHttpOverrides(createClient);

      (_dio.httpClientAdapter as IOHttpClientAdapter).createHttpClient =
          createClient;
    } else {
      HttpOverrides.global = null;
    }
  }

  ServerConfig? get config => _config;

  bool get isConfigured => _config != null && _config!.isValid;

  Map<String, String> _getAuthParams() {
    if (_config == null) throw Exception('Server not configured');

    final params = <String, String>{
      'u': _config!.username,
      'v': _apiVersion,
      'c': _clientName,
      'f': 'json',
    };

    if (_config!.useLegacyAuth) {
      params['p'] = _config!.password;
    } else {
      final salt = const Uuid().v4().substring(0, 8);
      final token =
          md5.convert(utf8.encode('${_config!.password}$salt')).toString();
      params['t'] = token;
      params['s'] = salt;
    }

    return params;
  }

  Map<String, String>? _stableAuthParams;
  String? _clientSalt;

  void _ensureStableAuthParams() {
    if (_stableAuthParams != null) return;
    if (_config == null) return;

    final params = <String, String>{
      'u': _config!.username,
      'v': _apiVersion,
      'c': _clientName,
      'f': 'json',
    };

    if (_config!.useLegacyAuth) {
      params['p'] = _config!.password;
    } else {
      final salt = _clientSalt ?? 'fallback_salt';
      final token =
          md5.convert(utf8.encode('${_config!.password}$salt')).toString();
      params['t'] = token;
      params['s'] = salt;
    }
    _stableAuthParams = params;
  }

  String _buildUrl(String endpoint, [Map<String, String>? extraParams]) {
    if (_config == null) throw Exception('Server not configured');

    final params = _getAuthParams();
    if (extraParams != null) {
      params.addAll(extraParams);
    }

    if (_config!.selectedMusicFolderIds.isNotEmpty) {
      params['musicFolderId'] = _config!.selectedMusicFolderIds.first;
    }

    final queryString = params.entries
        .map(
          (e) =>
              '${Uri.encodeComponent(e.key)}=${Uri.encodeComponent(e.value)}',
        )
        .join('&');

    return '$activeBaseUrl/rest/$endpoint?$queryString';
  }

  Future<Map<String, dynamic>> _request(
    String endpoint, [
    Map<String, String>? params,
  ]) async {
    // The car can ask for a song while the app is still starting.
    await startup;
    final url = _buildUrl(endpoint, params);

    try {
      final response = await _dio.get(url);
      final data = response.data;

      if (data is String) {
        return json.decode(data);
      }

      final subsonicResponse = data['subsonic-response'];
      if (subsonicResponse == null) {
        throw Exception('Invalid response format');
      }

      if (subsonicResponse['status'] != 'ok') {
        final error = subsonicResponse['error'];
        throw Exception(error?['message'] ?? 'Unknown error');
      }

      return subsonicResponse;
    } on DioException catch (e) {
      switch (e.type) {
        case DioExceptionType.connectionTimeout:
        case DioExceptionType.sendTimeout:
        case DioExceptionType.receiveTimeout:
          throw Exception('Connection timed out. Check your server URL.');
        case DioExceptionType.connectionError:
          final cause = e.error?.toString() ?? '';
          if (cause.contains('HandshakeException') ||
              cause.contains('CERTIFICATE_VERIFY_FAILED') ||
              cause.contains('SSL')) {
            throw Exception(
                'SSL certificate error. Enable "Allow Self-Signed Certificates" for custom CA servers.');
          }
          throw Exception(
              'Cannot connect to server. Check the URL and your internet connection.');
        case DioExceptionType.badResponse:
          final status = e.response?.statusCode;
          if (status == 401 || status == 403) {
            throw Exception('Invalid username or password.');
          }
          if (status == 404) {
            throw Exception('Server not found. Check your URL path.');
          }
          if (status != null && status >= 500) {
            throw Exception(
                'Server error ($status). The server failed to process the request.');
          }
          throw Exception('Request failed (HTTP $status).');
        default:
          throw Exception('Network error. Check your connection.');
      }
    }
  }

  Future<bool> ping() async {
    try {
      await _request('ping');
      return true;
    } catch (e) {
      return false;
    }
  }

  Future<PingResult> pingWithError() async {
    try {
      final response = await _request('ping');
      String? type = response['type'] as String?;
      final serverVersion = response['serverVersion'] as String?;
      final isOpenSubsonic = response['openSubsonic'] == true ||
          response['openSubsonic'] == 'true';

      if (type != null) {
        final lower = type.toLowerCase();
        if (lower.contains('octofiesta') ||
            lower.contains('octo-fiesta') ||
            lower.contains('fiesta')) {
          type = 'Octo-Fiesta';
        }
      } else if (isOpenSubsonic) {
        type = 'OpenSubsonic';
      }

      return PingResult(
        success: true,
        serverType: type,
        serverVersion: serverVersion,
      );
    } catch (e) {
      return PingResult(success: false, error: e.toString());
    }
  }

  Future<List<MusicFolder>> getMusicFolders() async {
    try {
      final response = await _request('getMusicFolders');
      final folders = <MusicFolder>[];

      final foldersData = response['musicFolders']?['musicFolder'];
      if (foldersData is List) {
        folders.addAll(
          foldersData.map(
            (f) => MusicFolder.fromJson(f as Map<String, dynamic>),
          ),
        );
      }

      return folders;
    } catch (e) {
      return [];
    }
  }

  String getCoverArtUrl(String? coverArt, {int size = 600}) {
    if (coverArt == null || _config == null) {
      return '';
    }
    if (coverArt.startsWith('http://') || coverArt.startsWith('https://')) {
      return coverArt;
    }
    _ensureStableAuthParams();

    final params = Map<String, String>.from(
      _stableAuthParams ?? _getAuthParams(),
    );
    params['id'] = coverArt;
    if (size > 0) {
      params['size'] = size.toString();
    }

    if (_config!.selectedMusicFolderIds.isNotEmpty) {
      params['musicFolderId'] = _config!.selectedMusicFolderIds.first;
    }

    final queryString = params.entries
        .map(
          (e) =>
              '${Uri.encodeComponent(e.key)}=${Uri.encodeComponent(e.value)}',
        )
        .join('&');

    return '$activeBaseUrl/rest/getCoverArt?$queryString';
  }

  String getDownloadUrl(String songId) {
    return _buildUrl('download', {'id': songId});
  }

  /// The file as stored on the server, never transcoded, even when the
  /// server transcodes for this client by default.
  String getOriginalStreamUrl(String songId) =>
      _buildUrl('stream', {'id': songId, 'format': 'raw'});

  String getStreamUrl(String songId, {int? maxBitRate, String? format}) {
    final params = <String, String>{'id': songId};
    if (maxBitRate != null && maxBitRate > 0) {
      params['maxBitRate'] = maxBitRate.toString();
    }
    if (format != null && format.isNotEmpty && format != 'raw') {
      params['format'] = format;
    }
    // A transcoded stream has no known size; Navidrome then announces an
    // estimate, so players can seek and know where the song ends.
    if (params.containsKey('format') || params.containsKey('maxBitRate')) {
      params['estimateContentLength'] = 'true';
    }
    return _buildUrl('stream', params);
  }

  Future<List<Artist>> getArtists() async {
    final response = await _request('getArtists');
    final rawArtists = <Artist>[];

    final artistsData = response['artists']?['index'];
    if (artistsData is List) {
      for (final index in artistsData) {
        final indexArtists = index['artist'];
        if (indexArtists is List) {
          for (final a in indexArtists) {
            if (a is! Map<String, dynamic>) continue;

            final participants = ArtistRef.parseList(a['artists']);
            if (participants != null && participants.length > 1) {
              for (final p in participants) {
                rawArtists.add(Artist(
                  id: p.id.isNotEmpty ? p.id : a['id']?.toString() ?? '',
                  name: p.name,
                  coverArt: p.effectiveCoverArt ?? a['coverArt']?.toString(),
                  albumCount: a['albumCount'] as int?,
                  artistImageUrl: a['artistImageUrl']?.toString(),
                ));
              }
              continue;
            }

            final name = a['name']?.toString() ?? '';
            final splits = ArtistRef.splitArtistNames(name);
            if (splits.length > 1) {
              for (final s in splits) {
                rawArtists.add(Artist(
                  id: a['id']?.toString() ?? '',
                  name: s,
                  coverArt: a['coverArt']?.toString(),
                  albumCount: a['albumCount'] as int?,
                  artistImageUrl: a['artistImageUrl']?.toString(),
                ));
              }
            } else {
              rawArtists.add(Artist.fromJson(a));
            }
          }
        }
      }
    }

    final uniqueMap = <String, Artist>{};
    for (final artist in rawArtists) {
      final key = artist.name.trim().toLowerCase();
      if (key.isEmpty) continue;
      if (!uniqueMap.containsKey(key)) {
        uniqueMap[key] = artist;
      } else {
        final existing = uniqueMap[key]!;
        if ((existing.id.isEmpty && artist.id.isNotEmpty) ||
            (existing.coverArt == null && artist.coverArt != null)) {
          uniqueMap[key] = Artist(
            id: artist.id.isNotEmpty ? artist.id : existing.id,
            name: existing.name,
            coverArt: artist.coverArt ?? existing.coverArt,
            albumCount: (existing.albumCount ?? 0) + (artist.albumCount ?? 0),
            artistImageUrl: artist.artistImageUrl ?? existing.artistImageUrl,
          );
        }
      }
    }

    final result = uniqueMap.values.toList();
    result.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return result;
  }

  Future<List<Song>> getAllSongs() async {

    return [];
  }

  Future<Artist> getArtist(String id) async {
    final response = await _request('getArtist', {'id': id});
    return Artist.fromJson(response['artist'] as Map<String, dynamic>);
  }

  Future<ArtistInfo?> getArtistInfo(String id) async {
    try {
      final response = await _request('getArtistInfo2', {'id': id});
      if (response['artistInfo2'] != null) {
        return ArtistInfo.fromJson(
            response['artistInfo2'] as Map<String, dynamic>);
      }
    } catch (_) {}

    try {
      final response = await _request('getArtistInfo', {'id': id});
      if (response['artistInfo'] != null) {
        return ArtistInfo.fromJson(
            response['artistInfo'] as Map<String, dynamic>);
      }
    } catch (_) {}

    return null;
  }

  Future<List<Album>> getAlbumList({
    String type = 'recent',
    int size = 20,
    int offset = 0,
  }) async {
    final response = await _request('getAlbumList2', {
      'type': type,
      'size': size.toString(),
      'offset': offset.toString(),
    });

    final albumsData =
        response['albumList2']?['album'] ?? response['albumList']?['album'];
    if (albumsData is List) {
      return albumsData
          .map((a) => Album.fromJson(a as Map<String, dynamic>))
          .toList();
    } else if (albumsData is Map<String, dynamic>) {
      return [Album.fromJson(albumsData)];
    }

    return [];
  }

  Future<Album> getAlbum(String id) async {
    final response = await _request('getAlbum', {'id': id});
    return Album.fromJson(response['album'] as Map<String, dynamic>);
  }

  Future<List<Song>> getAlbumSongs(String albumId) async {
    final response = await _request('getAlbum', {'id': albumId});
    final songsData = response['album']?['song'];
    if (songsData is List) {
      return songsData
          .map((s) => Song.fromJson(s as Map<String, dynamic>))
          .toList();
    } else if (songsData is Map<String, dynamic>) {
      return [Song.fromJson(songsData)];
    }
    return [];
  }

  Future<List<Album>> getArtistAlbums(String artistId) async {
    final response = await _request('getArtist', {'id': artistId});
    final albumsData = response['artist']?['album'];
    if (albumsData is List) {
      return albumsData
          .map((a) => Album.fromJson(a as Map<String, dynamic>))
          .toList();
    }
    return [];
  }

  Future<List<Playlist>> getPlaylists() async {
    final response = await _request('getPlaylists');
    final playlistsData = response['playlists']?['playlist'];
    if (playlistsData is List) {
      return playlistsData
          .map((p) => Playlist.fromJson(p as Map<String, dynamic>))
          .toList();
    }
    return [];
  }

  Future<Playlist> getPlaylist(String id) async {
    final response = await _request('getPlaylist', {'id': id});
    return Playlist.fromJson(response['playlist'] as Map<String, dynamic>);
  }

  /// Sets [image] (PNG or JPEG) as the cover of [playlistId] for every app
  /// of the server, through Octo. [settings] is the editor design, kept by
  /// Octo so another device can reopen it. Returns the new coverArt id:
  /// it changes on each upload, so image caches refresh.
  Future<String?> octoSetPlaylistImage(
    String playlistId,
    Uint8List image, {
    String? settings,
  }) async {
    final response = await _dio.post(
      _buildUrl('octo.setPlaylistImage'),
      data: FormData.fromMap({
        'id': playlistId,
        'image': MultipartFile.fromBytes(image, filename: 'cover.png'),
        if (settings != null) 'settings': settings,
      }),
    );
    final result = _checkResponse(response.data)['octoPlaylistImage'];
    return result is Map ? result['coverArt'] as String? : null;
  }

  /// Back to the automatic cover of [playlistId]; returns the new coverArt.
  Future<String?> octoDeletePlaylistImage(String playlistId) async {
    final response =
        await _request('octo.deletePlaylistImage', {'id': playlistId});
    final result = response['octoPlaylistImage'];
    return result is Map ? result['coverArt'] as String? : null;
  }

  /// Editor design saved with the cover of [playlistId], if any.
  Future<String?> octoGetPlaylistImageSettings(String playlistId) async {
    final response =
        await _request('octo.getPlaylistImageSettings', {'id': playlistId});
    final result = response['octoPlaylistImage'];
    return result is Map ? result['settings'] as String? : null;
  }

  /// What Octo lets this account do to its library, or null when the
  /// server has no library actions (plain Navidrome, older Octo).
  Future<LibraryActions?> octoGetLibraryActions() async {
    try {
      final response = await _request('getLibraryActions');
      final actions = response['libraryActions'];
      return actions is Map<String, dynamic>
          ? LibraryActions.fromJson(actions)
          : null;
    } catch (e) {
      debugPrint('SubsonicService: no library actions: $e');
      return null;
    }
  }

  /// Asks Octo to [action] ("remove" or "upgrade") the song [songId] of
  /// the account's library. Returns Octo's state for it: "queued",
  /// "skipped", or the outcome of the action.
  Future<String> octoLibraryAction(String songId, String action) async {
    final response =
        await _request('libraryAction', {'id': songId, 'action': action});
    final result = response['libraryAction'];
    return (result is Map ? result['state']?.toString() : null) ?? '';
  }

  /// Sends a problem report to Octo (OpenSubsonic extension
  /// "octoReportProblem"). The fields go in the request body, never in the
  /// address: the log can reach 100 KB. Returns the report id.
  Future<String?> octoReportProblem(Map<String, String> fields) async {
    final response = await _dio.post(
      _buildUrl('octo.reportProblem'),
      data: fields,
      options: Options(contentType: Headers.formUrlEncodedContentType),
    );
    final result = _checkResponse(response.data)['report'];
    return result is Map ? result['id']?.toString() : null;
  }

  /// Artists to pick in the guided setup (extension "octoTasteArtists").
  /// The picked ones are saved with star/unstar on the artist: Octo keeps
  /// the heart of an artist outside the library itself.
  Future<TasteArtists> octoGetTasteArtists({int count = 30}) async {
    final response =
        await _request('octo.getTasteArtists', {'count': '$count'});
    final result = response['tasteArtists'];
    return result is Map<String, dynamic>
        ? TasteArtists.fromJson(result)
        : TasteArtists.empty;
  }

  Map<String, dynamic> _checkResponse(dynamic data) {
    final decoded = data is String ? json.decode(data) : data;
    final subsonicResponse = decoded['subsonic-response'];
    if (subsonicResponse == null) throw Exception('Invalid response format');
    if (subsonicResponse['status'] != 'ok') {
      throw Exception(subsonicResponse['error']?['message'] ?? 'Unknown error');
    }
    return subsonicResponse as Map<String, dynamic>;
  }

  Future<void> createPlaylist({
    required String name,
    String? comment,
    List<String>? songIds,
  }) async {

    String url = _buildUrl('createPlaylist', {'name': name});
    if (songIds != null && songIds.isNotEmpty) {
      for (final songId in songIds) {
        url += '&songId=${Uri.encodeComponent(songId)}';
      }
    }

    try {
      final response = await _dio.get(url);
      final data = response.data;

      final decoded = data is String ? json.decode(data) : data;
      final subsonicResponse = decoded['subsonic-response'];
      if (subsonicResponse == null) {
        throw Exception('Invalid response format');
      }

      if (subsonicResponse['status'] != 'ok') {
        final error = subsonicResponse['error'];
        throw Exception(error?['message'] ?? 'Unknown error');
      }
    } on DioException catch (e) {
      throw Exception('Network error: ${e.message}');
    }
  }

  Future<void> updatePlaylist({
    required String playlistId,
    String? name,
    String? comment,
    List<String>? songIdsToAdd,
    List<int>? songIndexesToRemove,
  }) async {
    final params = <String, String>{'playlistId': playlistId};
    if (name != null) params['name'] = name;
    if (comment != null) params['comment'] = comment;

    String url = _buildUrl('updatePlaylist', params);

    if (songIdsToAdd != null && songIdsToAdd.isNotEmpty) {
      for (final songId in songIdsToAdd) {
        url += '&songIdToAdd=${Uri.encodeComponent(songId)}';
      }
    }

    if (songIndexesToRemove != null && songIndexesToRemove.isNotEmpty) {
      for (final index in songIndexesToRemove) {
        url += '&songIndexToRemove=${Uri.encodeComponent(index.toString())}';
      }
    }

    debugPrint('updatePlaylist URL: ${_sanitizeUrl(url)}');

    try {
      final response = await _dio.get(url);
      final data = response.data;

      final decoded = data is String ? json.decode(data) : data;
      final subsonicResponse = decoded['subsonic-response'];
      if (subsonicResponse == null) {
        throw Exception('Invalid response format');
      }

      if (subsonicResponse['status'] != 'ok') {
        final error = subsonicResponse['error'];
        throw Exception(error?['message'] ?? 'Unknown error');
      }

      debugPrint('updatePlaylist successful');
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      if (status != null && status >= 500) {
        throw Exception(
            'Server error ($status). The server failed to process the request.');
      }
      throw Exception('Network error. Check your connection.');
    }
  }

  Future<void> deletePlaylist(String id) async {
    await _request('deletePlaylist', {'id': id});
  }

  Future<SearchResult> search(
    String query, {
    int artistCount = 20,
    int albumCount = 20,
    int songCount = 20,
  }) async {
    final response = await _request('search3', {
      'query': query,
      'artistCount': artistCount.toString(),
      'albumCount': albumCount.toString(),
      'songCount': songCount.toString(),
    });

    final searchResult = response['searchResult3'];
    debugPrint('SubsonicService: search3 response: searchResult=$searchResult');

    var artistList = searchResult?['artist'];
    var albumList = searchResult?['album'];
    var songList = searchResult?['song'];

    if (artistList != null && artistList is! List) {
      artistList = [artistList];
    }
    if (albumList != null && albumList is! List) {
      albumList = [albumList];
    }
    if (songList != null && songList is! List) {
      songList = [songList];
    }

    final artists = (artistList as List?)
            ?.map((a) => Artist.fromJson(a as Map<String, dynamic>))
            .toList() ??
        [];

    final albums = (albumList as List?)
            ?.map((a) => Album.fromJson(a as Map<String, dynamic>))
            .toList() ??
        [];

    final songs = (songList as List?)
            ?.map((s) => Song.fromJson(s as Map<String, dynamic>))
            .toList() ??
        [];

    debugPrint(
        'SubsonicService: search3 parsed: ${artists.length} artists, ${albums.length} albums, ${songs.length} songs');
    return SearchResult(artists: artists, albums: albums, songs: songs);
  }

  /// One page of all the songs of the library: Navidrome answers search3
  /// with an empty query by listing every song, so the whole library comes
  /// in a few requests instead of one per album. Octo adds no outside
  /// songs to queries under three characters.
  Future<List<Song>> getLibrarySongsPage({
    required int offset,
    int size = 500,
  }) async {
    final response = await _request('search3', {
      'query': '',
      'artistCount': '0',
      'albumCount': '0',
      'songCount': size.toString(),
      'songOffset': offset.toString(),
    });
    var songs = response['searchResult3']?['song'];
    if (songs == null) return const [];
    if (songs is! List) songs = [songs];
    return [
      for (final s in songs) Song.fromJson(s as Map<String, dynamic>),
    ];
  }

  Future<List<Song>> getRandomSongs({int size = 20, String? genre}) async {
    final params = <String, String>{'size': size.toString()};
    if (genre != null) params['genre'] = genre;

    final response = await _request('getRandomSongs', params);
    final songsData = response['randomSongs']?['song'];
    if (songsData is List) {
      return songsData
          .map((s) => Song.fromJson(s as Map<String, dynamic>))
          .toList();
    }
    return [];
  }

  Future<void> star({String? id, String? albumId, String? artistId}) async {
    final params = <String, String>{};
    if (id != null) params['id'] = id;
    if (albumId != null) params['albumId'] = albumId;
    if (artistId != null) params['artistId'] = artistId;
    await _request('star', params);
  }

  Future<void> unstar({String? id, String? albumId, String? artistId}) async {
    final params = <String, String>{};
    if (id != null) params['id'] = id;
    if (albumId != null) params['albumId'] = albumId;
    if (artistId != null) params['artistId'] = artistId;
    await _request('unstar', params);
  }

  Future<void> setRating(String id, int rating) async {
    if (rating < 0 || rating > 5) {
      throw ArgumentError('Rating must be between 0 and 5');
    }
    await _request('setRating', {'id': id, 'rating': rating.toString()});
  }

  Future<SearchResult> getStarred() async {
    final response = await _request('getStarred2');
    final starred = response['starred2'];

    final artists = (starred?['artist'] as List?)
            ?.map((a) => Artist.fromJson(a as Map<String, dynamic>))
            .toList() ??
        [];

    final albums = (starred?['album'] as List?)
            ?.map((a) => Album.fromJson(a as Map<String, dynamic>))
            .toList() ??
        [];

    final songs = (starred?['song'] as List?)
            ?.map((s) => Song.fromJson(s as Map<String, dynamic>))
            .toList() ??
        [];

    return SearchResult(artists: artists, albums: albums, songs: songs);
  }

  Future<void> scrobble(String id, {bool submission = true}) async {
    await _request('scrobble', {'id': id, 'submission': submission.toString()});
  }

  Set<String>? _extensions;
  String? _extensionsFor;

  /// Names of the OpenSubsonic extensions of the server, asked once per
  /// account. Empty when the server lists none or cannot be reached (it
  /// is asked again next time).
  Future<Set<String>> openSubsonicExtensions() async {
    final config = _config;
    if (config == null) return const {};
    final account = '${config.serverUrl}|${config.username}';
    if (_extensionsFor == account && _extensions != null) return _extensions!;
    try {
      final response = await _request('getOpenSubsonicExtensions');
      var list = response['openSubsonicExtensions'];
      if (list is! List) list = list == null ? const [] : [list];
      final names = {
        for (final e in list)
          if (e is Map && e['name'] != null) e['name'].toString(),
      };
      _extensions = names;
      _extensionsFor = account;
      return names;
    } catch (e) {
      debugPrint('SubsonicService: no OpenSubsonic extensions: $e');
      return const {};
    }
  }

  /// Saves the play queue of the account (OpenSubsonic "indexBasedQueue").
  Future<void> savePlayQueueByIndex(
    List<String> songIds,
    int currentIndex,
    Duration position,
  ) async {
    // Repeated id parameters do not fit the map of _request: the query is
    // built here.
    final params = <String, String>{
      'currentIndex': currentIndex.toString(),
      'position': position.inMilliseconds.toString(),
    };
    final base = _buildUrl('savePlayQueueByIndex', params);
    final ids = songIds.map((id) => 'id=${Uri.encodeQueryComponent(id)}');
    final response = await _dio.get('$base&${ids.join('&')}');
    _checkResponse(response.data);
  }

  /// The play queue the server keeps for the account, or null.
  Future<ServerQueue?> getPlayQueueByIndex() async {
    final response = await _request('getPlayQueueByIndex');
    final queue = response['playQueueByIndex'];
    return queue is Map<String, dynamic> ? ServerQueue.fromJson(queue) : null;
  }

  /// Tells the server what plays (OpenSubsonic "playbackReport"). Never
  /// counts as a scrobble: Octave scrobbles on its own, and Octo keeps one
  /// play out of both.
  Future<void> reportPlayback(
    String songId,
    String state,
    Duration position,
  ) async {
    await _request('reportPlayback', {
      'mediaId': songId,
      'mediaType': 'song',
      'positionMs': position.inMilliseconds.toString(),
      'state': state,
      'ignoreScrobble': 'true',
    });
  }

  Future<Map<String, dynamic>?> getLyrics({
    String? artist,
    String? title,
    String? id,
    int? duration,
  }) async {
    if (id != null && id.isNotEmpty) {
      final songLyrics = await getLyricsBySongId(id);
      if (songLyrics != null &&
          songLyrics['structuredLyrics'] is List &&
          (songLyrics['structuredLyrics'] as List).isNotEmpty) {
        return songLyrics;
      }
    }
    try {
      final params = <String, String>{};
      if (artist != null) params['artist'] = artist;
      if (title != null) params['title'] = title;

      final response = await _request('getLyrics', params);
      final lyrics = response['lyrics'] as Map<String, dynamic>?;
      if (lyrics != null && lyrics.isNotEmpty) return lyrics;
    } catch (_) {}

    if (title != null && title.isNotEmpty) {
      return await LrcLibService().searchLyrics(
        artist: artist,
        title: title,
        durationSeconds: duration,
      );
    }
    return null;
  }

  Future<Map<String, dynamic>?> getLyricsBySongId(String songId) async {
    try {
      final response = await _request('getLyricsBySongId', {'id': songId});
      return response['lyricsList'] as Map<String, dynamic>?;
    } catch (e) {
      return null;
    }
  }

  Future<List<Genre>> getGenres() async {
    final response = await _request('getGenres');
    final genresData = response['genres']?['genre'];
    if (genresData is List) {
      return genresData
          .map((g) => Genre.fromJson(g as Map<String, dynamic>))
          .where((g) => g.value.isNotEmpty)
          .toList()
        ..sort((a, b) => a.value.compareTo(b.value));
    }
    return [];
  }

  Future<List<Song>> getSongsByGenre(
    String genre, {
    int count = 50,
    int offset = 0,
  }) async {
    final response = await _request('getSongsByGenre', {
      'genre': genre,
      'count': count.toString(),
      'offset': offset.toString(),
    });
    final songsData = response['songsByGenre']?['song'];
    if (songsData is List) {
      return songsData
          .map((s) => Song.fromJson(s as Map<String, dynamic>))
          .toList();
    }
    return [];
  }

  Future<List<Album>> getAlbumsByGenre(
    String genre, {
    int size = 50,
    int offset = 0,
  }) async {
    try {
      final response = await _request('getAlbumList2', {
        'type': 'byGenre',
        'genre': genre,
        'size': size.toString(),
        'offset': offset.toString(),
      });
      final albumsData = response['albumList2']?['album'];
      if (albumsData is List) {
        return albumsData
            .map((a) => Album.fromJson(a as Map<String, dynamic>))
            .toList();
      }
      return [];
    } catch (e) {
      return [];
    }
  }

  Future<Map<String, dynamic>> jukeboxControl(
    String action, {
    int? index,
    int? offset,
    List<String>? ids,
    double? gain,
  }) async {
    final params = <String, String>{'action': action};
    if (index != null) params['index'] = index.toString();
    if (offset != null) params['offset'] = offset.toString();
    if (gain != null) params['gain'] = gain.toStringAsFixed(2);

    String url = _buildUrl('jukeboxControl', params);
    if (ids != null) {
      for (final id in ids) {
        url += '&id=${Uri.encodeComponent(id)}';
      }
    }

    try {
      final response = await _dio.get(url);
      final data = response.data;
      final sr = data is String
          ? json.decode(data)['subsonic-response']
          : data['subsonic-response'];
      if (sr == null || sr['status'] != 'ok') {
        throw Exception(sr?['error']?['message'] ?? 'Jukebox error');
      }
      return sr['jukeboxStatus'] as Map<String, dynamic>? ??
          sr['jukeboxPlaylist'] as Map<String, dynamic>? ??
          {};
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      if (status != null && status >= 500) {
        throw Exception(
            'Server error ($status). The server failed to process the request.');
      }
      throw Exception('Network error. Check your connection.');
    }
  }

  Future<Map<String, dynamic>> jukeboxGet() => jukeboxControl('get');
  Future<Map<String, dynamic>> jukeboxStatus() => jukeboxControl('status');
  Future<Map<String, dynamic>> jukeboxStart() => jukeboxControl('start');
  Future<Map<String, dynamic>> jukeboxStop() => jukeboxControl('stop');
  Future<Map<String, dynamic>> jukeboxSkip(int index, {int offset = 0}) =>
      jukeboxControl('skip', index: index, offset: offset);
  Future<Map<String, dynamic>> jukeboxAdd(List<String> ids) =>
      jukeboxControl('add', ids: ids);
  Future<Map<String, dynamic>> jukeboxClear() => jukeboxControl('clear');
  Future<Map<String, dynamic>> jukeboxSet(List<String> ids) =>
      jukeboxControl('set', ids: ids);
  Future<Map<String, dynamic>> jukeboxShuffle() => jukeboxControl('shuffle');
  Future<Map<String, dynamic>> jukeboxRemove(int index) =>
      jukeboxControl('remove', index: index);
  Future<Map<String, dynamic>> jukeboxSetGain(double gain) =>
      jukeboxControl('setGain', gain: gain);

  Future<List<RadioStation>> getInternetRadioStations() async {
    try {
      final response = await _request('getInternetRadioStations');
      final stationsData =
          response['internetRadioStations']?['internetRadioStation'];
      if (stationsData is List) {
        return stationsData
            .map((s) => RadioStation.fromJson(s as Map<String, dynamic>))
            .toList();
      }
      return [];
    } catch (e) {
      return [];
    }
  }

  Future<void> createInternetRadioStation({
    required String name,
    required String streamUrl,
    String? homePageUrl,
  }) async {
    final params = <String, String>{'name': name, 'streamUrl': streamUrl};
    if (homePageUrl != null && homePageUrl.isNotEmpty) {
      params['homepageUrl'] = homePageUrl;
    }
    await _request('createInternetRadioStation', params);
  }

  Future<void> updateInternetRadioStation({
    required String id,
    required String name,
    required String streamUrl,
    String? homePageUrl,
  }) async {
    final params = <String, String>{
      'id': id,
      'name': name,
      'streamUrl': streamUrl,
    };
    if (homePageUrl != null && homePageUrl.isNotEmpty) {
      params['homepageUrl'] = homePageUrl;
    }
    await _request('updateInternetRadioStation', params);
  }

  Future<void> deleteInternetRadioStation(String id) async {
    await _request('deleteInternetRadioStation', {'id': id});
  }

  Future<List<Song>> getSimilarSongs(String id, {int count = 50}) async {
    try {
      final response = await _request('getSimilarSongs2', {
        'id': id,
        'count': count.toString(),
      });
      final songsData = response['similarSongs2']?['song'];
      if (songsData is List) {
        return songsData
            .map((s) => Song.fromJson(s as Map<String, dynamic>))
            .toList();
      }
      return [];
    } catch (e) {
      try {
        final response = await _request('getSimilarSongs', {
          'id': id,
          'count': count.toString(),
        });
        final songsData = response['similarSongs']?['song'];
        if (songsData is List) {
          return songsData
              .map((s) => Song.fromJson(s as Map<String, dynamic>))
              .toList();
        }
      } catch (_) {}
      return [];
    }
  }

  Future<List<Song>> getArtistTopSongs(
    String artistId, {
    int count = 50,
  }) async {
    try {
      final artist = await getArtist(artistId);

      final response = await _request('getTopSongs', {
        'artist': artist.name,
        'count': count.toString(),
      });
      final songsData = response['topSongs']?['song'];
      if (songsData is List) {
        return songsData
            .map((s) => Song.fromJson(s as Map<String, dynamic>))
            .toList();
      }
      return [];
    } catch (e) {
      try {
        final albums = await getArtistAlbums(artistId);
        if (albums.isEmpty) return [];

        final songs = <Song>[];
        for (final album in albums.take(3)) {
          final albumSongs = await getAlbumSongs(album.id);
          songs.addAll(albumSongs);
          if (songs.length >= count) break;
        }
        return songs.take(count).toList();
      } catch (_) {
        return [];
      }
    }
  }
}

class SearchResult {
  final List<Artist> artists;
  final List<Album> albums;
  final List<Song> songs;

  SearchResult({
    required this.artists,
    required this.albums,
    required this.songs,
  });

  bool get isEmpty => artists.isEmpty && albums.isEmpty && songs.isEmpty;
}

class _TlsHttpOverrides extends HttpOverrides {
  final HttpClient Function() _factory;

  _TlsHttpOverrides(this._factory);

  @override
  HttpClient createHttpClient(SecurityContext? context) => _factory();
}

class _RealHttpOverrides extends HttpOverrides {}
