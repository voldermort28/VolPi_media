import 'dart:convert';
import 'dart:io' show HttpClient, Platform;
import 'dart:typed_data';
import 'package:flutter/foundation.dart' show compute, kIsWeb;
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import '../models/match_model.dart';
export '../models/match_model.dart';
import '../models/anime_model.dart';
import '../models/movie_model.dart';
import '../models/iptv_channel_model.dart';
import '../models/gdrive_model.dart';
import '../models/telegram_model.dart';

/// Top-level background-isolate JSON parsers accepting raw Uint8List bytes
/// (runs BOTH utf8.decode AND json.decode AND model construction off the Android TV UI thread)
List<MatchModel> _parseAndSortMatchesIsolate(Uint8List bytes) {
  final data = json.decode(utf8.decode(bytes));
  if (data is List && data.isNotEmpty) {
    final matches = data
        .whereType<Map>()
        .map((item) => MatchModel.fromJson(Map<String, dynamic>.from(item)))
        .toList();
    MatchModel.sortByPriority(matches);
    return matches;
  }
  return [];
}

List<MatchModel> _parseAndSortCatalogMatchesIsolate(Uint8List bytes) {
  final data = json.decode(utf8.decode(bytes));
  if (data is Map && data['metas'] is List) {
    final List list = data['metas'] as List;
    final matches = list
        .whereType<Map>()
        .map((item) => MatchModel.fromJson(Map<String, dynamic>.from(item)))
        .toList();
    MatchModel.sortByPriority(matches);
    return matches;
  }
  return [];
}

class HomeFootballSchedules {
  final List<MatchModel> muUpcoming;
  final Map<String, List<MatchModel>> nextRounds;
  final List<MatchModel> recentFinished;

  const HomeFootballSchedules({
    this.muUpcoming = const [],
    this.nextRounds = const {},
    this.recentFinished = const [],
  });

  static const HomeFootballSchedules empty = HomeFootballSchedules();
}

HomeFootballSchedules _parseHomeSchedulesIsolate(Uint8List bytes) {
  final data = json.decode(utf8.decode(bytes));
  if (data is! Map) return HomeFootballSchedules.empty;

  List<MatchModel> parseList(dynamic raw) {
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((item) => MatchModel.fromJson(Map<String, dynamic>.from(item)))
        .toList();
  }

  final muUpcoming = parseList(data['muUpcoming']);
  final recentFinished = parseList(data['recentFinished']);
  final Map<String, List<MatchModel>> nextRounds = {};
  if (data['nextRounds'] is Map) {
    (data['nextRounds'] as Map).forEach((k, v) {
      nextRounds[k.toString()] = parseList(v);
    });
  }

  return HomeFootballSchedules(
    muUpcoming: muUpcoming,
    nextRounds: nextRounds,
    recentFinished: recentFinished,
  );
}

List<IptvChannelModel> _parseIptvChannelsIsolate(Uint8List bytes) {
  final data = json.decode(utf8.decode(bytes));
  if (data is List) {
    return data
        .whereType<Map>()
        .map<IptvChannelModel>((item) => IptvChannelModel.fromJson(Map<String, dynamic>.from(item)))
        .toList();
  }
  return [];
}

List<AnimeModel> _parseAnimeCatalogIsolate(Uint8List bytes) {
  final data = json.decode(utf8.decode(bytes));
  if (data is Map && data['metas'] is List) {
    return (data['metas'] as List)
        .whereType<Map>()
        .map((item) => AnimeModel.fromJson(Map<String, dynamic>.from(item)))
        .toList();
  }
  return [];
}

AnimeModel? _parseAnimeDetailsIsolate(Uint8List bytes) {
  final data = json.decode(utf8.decode(bytes));
  if (data is Map && data['meta'] is Map) {
    return AnimeModel.fromJson(Map<String, dynamic>.from(data['meta'] as Map));
  }
  return null;
}

GDriveFolderContentResult? _parseGDriveFolderIsolate(Uint8List bytes) {
  final data = json.decode(utf8.decode(bytes));
  if (data is Map) {
    return GDriveFolderContentResult.fromJson(Map<String, dynamic>.from(data));
  }
  return null;
}

TelegramChannelVideosResult? _parseTelegramVideosIsolate(Uint8List bytes) {
  final data = json.decode(utf8.decode(bytes));
  if (data is Map) {
    return TelegramChannelVideosResult.fromJson(Map<String, dynamic>.from(data));
  }
  return null;
}

class _TimedCacheEntry<T> {
  final T value;
  final DateTime cachedAt;
  const _TimedCacheEntry(this.value, this.cachedAt);
}

class ApiService {
  static const String defaultHost = 'https://stremio.laboon.vn';
  static ApiService? _activeInstance;

  final String baseUrl;
  final http.Client _client;

  HomeFootballSchedules? _homeSchedulesCache;
  DateTime? _homeSchedulesCachedAt;
  Future<HomeFootballSchedules>? _inFlightHomeSchedules;

  final Map<String, _TimedCacheEntry<List<MatchModel>>> _matchesCache = {};
  final Map<String, Future<List<MatchModel>>> _inFlightMatches = {};

  _TimedCacheEntry<List<IptvChannelModel>>? _iptvChannelsCache;
  Future<List<IptvChannelModel>>? _inFlightIptvChannels;

  final Map<String, _TimedCacheEntry<List<AnimeModel>>> _animeCatalogCache = {};
  final Map<String, Future<List<AnimeModel>>> _inFlightAnimeCatalog = {};

  static http.Client _createDefaultClient() {
    if (kIsWeb) return http.Client();
    final ioHttp = HttpClient()
      ..connectionTimeout = const Duration(seconds: 8)
      ..idleTimeout = const Duration(seconds: 15)
      ..maxConnectionsPerHost = 6
      ..autoUncompress = true;
    return IOClient(ioHttp);
  }

  ApiService({this.baseUrl = defaultHost, http.Client? client})
      : _client = client ?? _createDefaultClient() {
    _activeInstance = this;
  }

  http.Client get client => _client;

  /// Giải phóng toàn bộ bộ nhớ đệm ngắn hạn khi Android TV báo thiếu RAM
  void clearMemoryCaches() {
    _homeSchedulesCache = null;
    _homeSchedulesCachedAt = null;
    _matchesCache.clear();
    _iptvChannelsCache = null;
    _animeCatalogCache.clear();
  }

  static void clearGlobalMemoryCaches() {
    _activeInstance?.clearMemoryCaches();
  }

  void dispose() {
    clearMemoryCaches();
    _client.close();
  }

  /// Fetches Vietnam-time (GMT+7) upcoming MU 10 matches, next-round league schedules, and 10h recent finished matches.
  Future<HomeFootballSchedules> getHomeFootballSchedules({bool forceRefresh = false}) async {
    if (!forceRefresh &&
        _homeSchedulesCache != null &&
        _homeSchedulesCachedAt != null &&
        DateTime.now().difference(_homeSchedulesCachedAt!).inMinutes < 10) {
      return _homeSchedulesCache!;
    }
    if (!forceRefresh && _inFlightHomeSchedules != null) {
      return _inFlightHomeSchedules!;
    }

    final future = _fetchHomeFootballSchedules(forceRefresh: forceRefresh);
    _inFlightHomeSchedules = future;
    try {
      return await future;
    } finally {
      if (_inFlightHomeSchedules == future) {
        _inFlightHomeSchedules = null;
      }
    }
  }

  Future<HomeFootballSchedules> _fetchHomeFootballSchedules({required bool forceRefresh}) async {
    final url = forceRefresh
        ? '$baseUrl/api/football/home-schedules?force=1&_t=${DateTime.now().millisecondsSinceEpoch}'
        : '$baseUrl/api/football/home-schedules';

    try {
      final res = await _client.get(Uri.parse(url)).timeout(const Duration(seconds: 12));
      if (res.statusCode == 200) {
        final parsed = await compute(_parseHomeSchedulesIsolate, res.bodyBytes);
        _homeSchedulesCache = parsed;
        _homeSchedulesCachedAt = DateTime.now();
        return parsed;
      }
    } catch (_) {}
    return _homeSchedulesCache ?? HomeFootballSchedules.empty;
  }

  // =========================================================================
  // 1. FOOTBALL / XÔI LẠC TV & SOCOLIVE TV
  // =========================================================================

  /// Fetches live matches (with 45s in-memory cache & in-flight deduplication to avoid duplicate TV startup/search storms).
  Future<List<MatchModel>> getLiveMatches({bool forceRefresh = false, String source = 'xoilac'}) async {
    final src = source.toLowerCase();
    if (!forceRefresh) {
      final cached = _matchesCache[src];
      if (cached != null && DateTime.now().difference(cached.cachedAt).inSeconds < 45) {
        return cached.value;
      }
      final existing = _inFlightMatches[src];
      if (existing != null) return existing;
    }

    final future = _fetchLiveMatches(src, forceRefresh: forceRefresh);
    _inFlightMatches[src] = future;
    try {
      final result = await future;
      if (result.isNotEmpty) {
        _matchesCache[src] = _TimedCacheEntry(result, DateTime.now());
      }
      return result;
    } finally {
      if (_inFlightMatches[src] == future) {
        _inFlightMatches.remove(src);
      }
    }
  }

  Future<List<MatchModel>> _fetchLiveMatches(String src, {required bool forceRefresh}) async {
    final timestamp = DateTime.now().millisecondsSinceEpoch;

    // 1. Try direct API endpoint first (richest metadata & logo URLs)
    String apiUrl = '$baseUrl/api/matches?_t=$timestamp';
    if (src == 'gavang') {
      apiUrl = '$baseUrl/api/gavang/matches?_t=$timestamp';
    } else if (src == 'vebo') {
      apiUrl = '$baseUrl/api/vebo/matches?_t=$timestamp';
    } else if (src == 'socolive') {
      apiUrl = '$baseUrl/api/socolive/matches?_t=$timestamp';
    }

    try {
      final res = await _client.get(Uri.parse(apiUrl)).timeout(const Duration(seconds: 10));
      if (res.statusCode == 200) {
        final matches = await compute(_parseAndSortMatchesIsolate, res.bodyBytes);
        if (matches.isNotEmpty) return matches;
      }
    } catch (_) {}

    // Gà Vàng & Về Bờ không có Stremio catalog; tuyệt đối không fallback nhầm sang Xôi Lạc!
    if (src == 'gavang' || src == 'vebo') {
      return [];
    }

    // 2. Fallback to Stremio catalog endpoint (chỉ dành cho xoilac & socolive)
    String catalogPath = 'xoilac/catalog/tv/xoilac-catalog.json';
    if (src == 'socolive') {
      catalogPath = 'socolive/catalog/tv/socolive-catalog.json';
    }
    final catalogUrl = forceRefresh
        ? '$baseUrl/$catalogPath?_t=$timestamp'
        : '$baseUrl/$catalogPath';

    try {
      final res = await _client.get(Uri.parse(catalogUrl)).timeout(const Duration(seconds: 10));
      if (res.statusCode == 200) {
        return await compute(_parseAndSortCatalogMatchesIsolate, res.bodyBytes);
      }
    } catch (_) {}
    return [];
  }

  /// Fetches available stream channels (with BLV names and proxy headers) for a match.
  Future<List<StreamChannel>> getMatchStreams(String matchId, {String? source}) async {
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final isGavang = matchId.startsWith('gavang:') || (source != null && source.toLowerCase() == 'gavang');
    final isVebo = matchId.startsWith('vebo:') || (source != null && source.toLowerCase() == 'vebo');
    final isSoco = matchId.startsWith('socolive:') || (source != null && source.toLowerCase() == 'socolive');

    // 1. Direct REST stream endpoints for Gà Vàng & Về Bờ
    if (isGavang) {
      final directUrl = '$baseUrl/api/gavang/streams/$matchId?_t=$timestamp';
      try {
        final res = await _client.get(Uri.parse(directUrl)).timeout(const Duration(seconds: 12));
        if (res.statusCode == 200) {
          final data = json.decode(utf8.decode(res.bodyBytes));
          if (data is Map && data['streams'] is List) {
            final parsed = (data['streams'] as List)
                .whereType<Map>()
                .map((item) => StreamChannel.fromJson(Map<String, dynamic>.from(item)))
                .toList();
            if (parsed.isNotEmpty) return parsed;
          }
        }
      } catch (_) {}
    }

    if (isVebo) {
      final directUrl = '$baseUrl/api/vebo/streams/$matchId?_t=$timestamp';
      try {
        final res = await _client.get(Uri.parse(directUrl)).timeout(const Duration(seconds: 12));
        if (res.statusCode == 200) {
          final data = json.decode(utf8.decode(res.bodyBytes));
          if (data is Map && data['streams'] is List) {
            final parsed = (data['streams'] as List)
                .whereType<Map>()
                .map((item) => StreamChannel.fromJson(Map<String, dynamic>.from(item)))
                .toList();
            if (parsed.isNotEmpty) return parsed;
          }
        }
      } catch (_) {}
    }

    // 2. Standard Stremio stream endpoint fallback
    String streamPath = 'xoilac/stream/tv';
    if (isGavang || isVebo) {
      streamPath = 'stream/tv';
    } else if (isSoco) {
      streamPath = 'socolive/stream/tv';
    }
    final url = '$baseUrl/$streamPath/$matchId.json?_t=$timestamp';

    try {
      final res = await _client.get(Uri.parse(url)).timeout(const Duration(seconds: 12));
      if (res.statusCode == 200) {
        final data = json.decode(utf8.decode(res.bodyBytes));
        if (data is Map && data['streams'] is List) {
          return (data['streams'] as List)
              .whereType<Map>()
              .map((item) => StreamChannel.fromJson(Map<String, dynamic>.from(item)))
              .toList();
        }
      }
    } catch (_) {}
    return [];
  }

  // =========================================================================
  // 2. YUMEI ANIME & TOKUSATSU
  // =========================================================================

  Future<List<AnimeModel>> getAnimeCatalog(String catalogId, {String? genre, bool forceRefresh = false}) async {
    final cacheKey = '$catalogId|${genre ?? ''}';
    if (!forceRefresh) {
      final cached = _animeCatalogCache[cacheKey];
      if (cached != null && DateTime.now().difference(cached.cachedAt).inMinutes < 3) {
        return cached.value;
      }
      final existing = _inFlightAnimeCatalog[cacheKey];
      if (existing != null) return existing;
    }

    final future = _fetchAnimeCatalog(catalogId, genre: genre);
    _inFlightAnimeCatalog[cacheKey] = future;
    try {
      final result = await future;
      if (result.isNotEmpty) {
        _animeCatalogCache[cacheKey] = _TimedCacheEntry(result, DateTime.now());
      }
      return result;
    } finally {
      if (_inFlightAnimeCatalog[cacheKey] == future) {
        _inFlightAnimeCatalog.remove(cacheKey);
      }
    }
  }

  Future<List<AnimeModel>> _fetchAnimeCatalog(String catalogId, {String? genre}) async {
    final String catalogType = catalogId == 'yumei-movies' ? 'movie' : 'series';
    String url = '$baseUrl/catalog/$catalogType/$catalogId.json';
    if (genre != null && genre.isNotEmpty) {
      url = '$baseUrl/catalog/$catalogType/$catalogId/genre=${Uri.encodeComponent(genre)}.json';
    }

    try {
      final res = await _client.get(Uri.parse(url)).timeout(const Duration(seconds: 10));
      if (res.statusCode == 200) {
        return await compute(_parseAnimeCatalogIsolate, res.bodyBytes);
      }
    } catch (_) {}
    return [];
  }

  Future<AnimeModel?> getAnimeDetails(String animeId, {String type = 'series'}) async {
    final url = '$baseUrl/meta/$type/$animeId.json';
    try {
      final res = await _client.get(Uri.parse(url)).timeout(const Duration(seconds: 10));
      if (res.statusCode == 200) {
        return await compute(_parseAnimeDetailsIsolate, res.bodyBytes);
      }
    } catch (_) {}
    return null;
  }

  Future<List<StreamChannel>> getAnimeEpisodeStreams(
    String animeId,
    int season,
    int episode, {
    String type = 'series',
  }) async {
    final String streamId = type == 'movie' ? animeId : '$animeId:$season:$episode';
    final url = '$baseUrl/stream/$type/$streamId.json';

    try {
      final res = await _client.get(Uri.parse(url)).timeout(const Duration(seconds: 12));
      if (res.statusCode == 200) {
        final data = json.decode(utf8.decode(res.bodyBytes));
        if (data is Map && data['streams'] is List && (data['streams'] as List).isNotEmpty) {
          final List list = data['streams'] as List;
          return list
              .where((s) => s is Map && s['url'] != null && s['url'].toString().startsWith('http'))
              .map<StreamChannel>((s) => StreamChannel.fromJson(Map<String, dynamic>.from(s as Map)))
              .toList();
        }
      }
    } catch (_) {}
    return [];
  }

  Future<String?> getAnimeEpisodeStream(
    String animeId,
    int season,
    int episode, {
    String type = 'series',
    String? variant,
  }) async {
    final streams = await getAnimeEpisodeStreams(animeId, season, episode, type: type);
    if (streams.isEmpty) return null;

    if (variant != null) {
      final isSub = variant.toUpperCase() == 'SUB';
      final match = streams.firstWhere(
        (s) => isSub
            ? (s.title.toLowerCase().contains('phụ đề') || s.title.toLowerCase().contains('sub'))
            : (s.title.toLowerCase().contains('thuyết minh') || s.title.toLowerCase().contains('dub')),
        orElse: () => streams.first,
      );
      return match.url;
    }
    return streams.first.url;
  }

  // =========================================================================
  // 3. VLFILM / KHO PHIM BÍ MẬT (PROFILE PASSCODE 3105)
  // =========================================================================

  Future<List<MovieModel>> getVlxxCatalog({String? searchQuery, int skip = 0, String? genre}) async {
    String url = skip > 0
        ? '$baseUrl/vlxx/catalog/movie/vlxx-catalog/skip=$skip.json'
        : '$baseUrl/vlxx/catalog/movie/vlxx-catalog.json';
    if (searchQuery != null && searchQuery.trim().isNotEmpty) {
      final encoded = Uri.encodeComponent(searchQuery.trim());
      url = skip > 0
          ? '$baseUrl/vlxx/catalog/movie/vlxx-catalog/search=$encoded&skip=$skip.json'
          : '$baseUrl/vlxx/catalog/movie/vlxx-catalog/search=$encoded.json';
    } else if (genre != null && genre.isNotEmpty && genre != 'Tất cả') {
      final encodedGenre = Uri.encodeComponent(genre);
      url = skip > 0
          ? '$baseUrl/vlxx/catalog/movie/vlxx-catalog/genre=$encodedGenre&skip=$skip.json'
          : '$baseUrl/vlxx/catalog/movie/vlxx-catalog/genre=$encodedGenre.json';
    }

    try {
      final res = await _client.get(Uri.parse(url)).timeout(const Duration(seconds: 10));
      if (res.statusCode == 200) {
        final data = json.decode(utf8.decode(res.bodyBytes));
        if (data is Map && data['metas'] is List) {
          return (data['metas'] as List)
              .whereType<Map>()
              .map((item) => MovieModel.fromJson(Map<String, dynamic>.from(item)))
              .toList();
        }
      }
    } catch (e) {
      // Log error
    }
    return [];
  }

  /// Get direct master.m3u8 proxy URLs for VLFilm
  List<StreamChannel> getVlxxStreams(String rawId) {
    final cleanId = rawId.replaceFirst('vlxx:', '');
    return [
      StreamChannel(
        name: 'VLFilm',
        title: 'Server #1 (Full HD - Không quảng cáo)',
        url: '$baseUrl/hls/$cleanId/1/master.m3u8',
        headers: {},
      ),
      StreamChannel(
        name: 'VLFilm',
        title: 'Server #2 (Full HD - Không quảng cáo)',
        url: '$baseUrl/hls/$cleanId/2/master.m3u8',
        headers: {},
      ),
    ];
  }

  // =========================================================================
  // 3.1 VIET69 / KHO PHIM RIÊNG TƯ (TAB MỚI)
  // =========================================================================

  Future<List<MovieModel>> getViet69Catalog({String? searchQuery, int skip = 0, String? genre}) async {
    String url = skip > 0
        ? '$baseUrl/viet69/catalog/movie/viet69-catalog/skip=$skip.json'
        : '$baseUrl/viet69/catalog/movie/viet69-catalog.json';
    if (searchQuery != null && searchQuery.trim().isNotEmpty) {
      final encoded = Uri.encodeComponent(searchQuery.trim());
      url = skip > 0
          ? '$baseUrl/viet69/catalog/movie/viet69-catalog/search=$encoded&skip=$skip.json'
          : '$baseUrl/viet69/catalog/movie/viet69-catalog/search=$encoded.json';
    } else if (genre != null && genre.isNotEmpty && genre != 'Tất cả') {
      final encodedGenre = Uri.encodeComponent(genre);
      url = skip > 0
          ? '$baseUrl/viet69/catalog/movie/viet69-catalog/genre=$encodedGenre&skip=$skip.json'
          : '$baseUrl/viet69/catalog/movie/viet69-catalog/genre=$encodedGenre.json';
    }

    try {
      final res = await _client.get(Uri.parse(url)).timeout(const Duration(seconds: 10));
      if (res.statusCode == 200) {
        final data = json.decode(utf8.decode(res.bodyBytes));
        if (data is Map && data['metas'] is List) {
          return (data['metas'] as List)
              .whereType<Map>()
              .map((item) => MovieModel.fromJson(Map<String, dynamic>.from(item)))
              .toList();
        }
      }
    } catch (e) {
      // Log error
    }
    return [];
  }

  /// Get direct master.m3u8 proxy URLs for Viet69
  List<StreamChannel> getViet69Streams(String rawId) {
    final cleanId = rawId.replaceFirst('viet69:', '');
    return [
      StreamChannel(
        name: 'Viet69',
        title: 'Server #2 (Full HD M3U8 - Không quảng cáo)',
        url: '$baseUrl/viet69/hls/$cleanId/2/master.m3u8',
        headers: {},
      ),
      StreamChannel(
        name: 'Viet69',
        title: 'Server #1 (Full HD - Không quảng cáo)',
        url: '$baseUrl/viet69/hls/$cleanId/1/master.m3u8',
        headers: {},
      ),
    ];
  }

  // =========================================================================
  // 3.2 XNHAU / KHO PHIM RIÊNG TƯ MỚI (TAB XNHAU)
  // =========================================================================

  Future<List<MovieModel>> getXnhauCatalog({String? searchQuery, int skip = 0, String? genre}) async {
    String url = skip > 0
        ? '$baseUrl/xnhau/catalog/movie/xnhau-catalog/skip=$skip.json'
        : '$baseUrl/xnhau/catalog/movie/xnhau-catalog.json';
    if (searchQuery != null && searchQuery.trim().isNotEmpty) {
      final encoded = Uri.encodeComponent(searchQuery.trim());
      url = skip > 0
          ? '$baseUrl/xnhau/catalog/movie/xnhau-catalog/search=$encoded&skip=$skip.json'
          : '$baseUrl/xnhau/catalog/movie/xnhau-catalog/search=$encoded.json';
    } else if (genre != null && genre.isNotEmpty && genre != 'Tất cả') {
      final encodedGenre = Uri.encodeComponent(genre);
      url = skip > 0
          ? '$baseUrl/xnhau/catalog/movie/xnhau-catalog/genre=$encodedGenre&skip=$skip.json'
          : '$baseUrl/xnhau/catalog/movie/xnhau-catalog/genre=$encodedGenre.json';
    }

    try {
      final res = await _client.get(Uri.parse(url)).timeout(const Duration(seconds: 10));
      if (res.statusCode == 200) {
        final data = json.decode(utf8.decode(res.bodyBytes));
        if (data is Map && data['metas'] is List) {
          return (data['metas'] as List)
              .whereType<Map>()
              .map((item) => MovieModel.fromJson(Map<String, dynamic>.from(item)))
              .toList();
        }
      }
    } catch (e) {
      // Log error
    }
    return [];
  }

  /// Get direct MP4 stream URLs for xNhau
  List<StreamChannel> getXnhauStreams(String rawId) {
    final cleanId = rawId.replaceFirst('xnhau:', '');
    return [
      StreamChannel(
        name: 'xNhau',
        title: 'Server #1 (Full HD - Trực tiếp)',
        url: '$baseUrl/xnhau/stream/$cleanId/1.mp4',
        headers: {},
      ),
      StreamChannel(
        name: 'xNhau',
        title: 'Server #2 (Chuẩn SD - Dự phòng)',
        url: '$baseUrl/xnhau/stream/$cleanId/2.mp4',
        headers: {},
      ),
    ];
  }

  // =========================================================================
  // 3.3 QMH / KHO PHIM RIÊNG TƯ MỚI (TAB QMH)
  // =========================================================================

  Future<List<MovieModel>> getQmhCatalog({String? searchQuery, int skip = 0, String? genre}) async {
    String url = skip > 0
        ? '$baseUrl/qmh/catalog/movie/qmh-catalog/skip=$skip.json'
        : '$baseUrl/qmh/catalog/movie/qmh-catalog.json';
    if (searchQuery != null && searchQuery.trim().isNotEmpty) {
      final encoded = Uri.encodeComponent(searchQuery.trim());
      url = skip > 0
          ? '$baseUrl/qmh/catalog/movie/qmh-catalog/search=$encoded&skip=$skip.json'
          : '$baseUrl/qmh/catalog/movie/qmh-catalog/search=$encoded.json';
    } else if (genre != null && genre.isNotEmpty && genre != 'Tất cả') {
      final encodedGenre = Uri.encodeComponent(genre);
      url = skip > 0
          ? '$baseUrl/qmh/catalog/movie/qmh-catalog/genre=$encodedGenre&skip=$skip.json'
          : '$baseUrl/qmh/catalog/movie/qmh-catalog/genre=$encodedGenre.json';
    }

    try {
      final res = await _client.get(Uri.parse(url)).timeout(const Duration(seconds: 10));
      if (res.statusCode == 200) {
        final data = json.decode(utf8.decode(res.bodyBytes));
        if (data is Map && data['metas'] is List) {
          return (data['metas'] as List)
              .whereType<Map>()
              .map((item) => MovieModel.fromJson(Map<String, dynamic>.from(item)))
              .toList();
        }
      }
    } catch (e) {
      // Log error
    }
    return [];
  }

  /// Get HLS stream URLs for QMH
  List<StreamChannel> getQmhStreams(String rawId) {
    final cleanId = rawId.replaceFirst('qmh:', '');
    return [
      StreamChannel(
        name: 'QMH',
        title: 'Server #1 (Full HD M3U8 - Không quảng cáo)',
        url: '$baseUrl/qmh/hls/$cleanId/master.m3u8',
        headers: {},
      ),
    ];
  }

  // =========================================================================
  // 3.4 HEOAV / KHO PHIM RIÊNG TƯ MỚI (TAB HEOAV)
  // =========================================================================

  Future<List<MovieModel>> getHeoavCatalog({String? searchQuery, int skip = 0, String? genre}) async {
    String url = skip > 0
        ? '$baseUrl/heoav/catalog/movie/heoav-catalog/skip=$skip.json'
        : '$baseUrl/heoav/catalog/movie/heoav-catalog.json';
    if (searchQuery != null && searchQuery.trim().isNotEmpty) {
      final encoded = Uri.encodeComponent(searchQuery.trim());
      url = skip > 0
          ? '$baseUrl/heoav/catalog/movie/heoav-catalog/search=$encoded&skip=$skip.json'
          : '$baseUrl/heoav/catalog/movie/heoav-catalog/search=$encoded.json';
    } else if (genre != null && genre.isNotEmpty && genre != 'Tất cả') {
      final encodedGenre = Uri.encodeComponent(genre);
      url = skip > 0
          ? '$baseUrl/heoav/catalog/movie/heoav-catalog/genre=$encodedGenre&skip=$skip.json'
          : '$baseUrl/heoav/catalog/movie/heoav-catalog/genre=$encodedGenre.json';
    }

    try {
      final res = await _client.get(Uri.parse(url)).timeout(const Duration(seconds: 12));
      if (res.statusCode == 200) {
        final data = json.decode(utf8.decode(res.bodyBytes));
        if (data is Map && data['metas'] is List) {
          return (data['metas'] as List)
              .whereType<Map>()
              .map((item) => MovieModel.fromJson(Map<String, dynamic>.from(item)))
              .toList();
        }
      }
    } catch (e) {
      // Log error
    }
    return [];
  }

  /// Get HLS stream URLs for HeoAV
  List<StreamChannel> getHeoavStreams(String rawId) {
    final cleanId = rawId.replaceFirst('heoav:', '');
    return [
      StreamChannel(
        name: 'HeoAV',
        title: 'Server #1 (Full HD M3U8 - Không quảng cáo)',
        url: '$baseUrl/heoav/hls/$cleanId/master.m3u8',
        headers: {},
      ),
    ];
  }

  // =========================================================================
  // 3.5 PHE69 / KHO PHIM RIÊNG TƯ MỚI (TAB PHE69)
  // =========================================================================

  Future<List<MovieModel>> getPhe69Catalog({String? searchQuery, int skip = 0, String? genre}) async {
    String url = skip > 0
        ? '$baseUrl/phe69/catalog/movie/phe69-catalog/skip=$skip.json'
        : '$baseUrl/phe69/catalog/movie/phe69-catalog.json';
    if (searchQuery != null && searchQuery.trim().isNotEmpty) {
      final encoded = Uri.encodeComponent(searchQuery.trim());
      url = skip > 0
          ? '$baseUrl/phe69/catalog/movie/phe69-catalog/search=$encoded&skip=$skip.json'
          : '$baseUrl/phe69/catalog/movie/phe69-catalog/search=$encoded.json';
    } else if (genre != null && genre.isNotEmpty && genre != 'Tất cả') {
      final encodedGenre = Uri.encodeComponent(genre);
      url = skip > 0
          ? '$baseUrl/phe69/catalog/movie/phe69-catalog/genre=$encodedGenre&skip=$skip.json'
          : '$baseUrl/phe69/catalog/movie/phe69-catalog/genre=$encodedGenre.json';
    }

    try {
      final res = await _client.get(Uri.parse(url)).timeout(const Duration(seconds: 12));
      if (res.statusCode == 200) {
        final data = json.decode(utf8.decode(res.bodyBytes));
        if (data is Map && data['metas'] is List) {
          return (data['metas'] as List)
              .whereType<Map>()
              .map((item) => MovieModel.fromJson(Map<String, dynamic>.from(item)))
              .toList();
        }
      }
    } catch (e) {
      // Log error
    }
    return [];
  }

  /// Get HLS stream URLs for Phe69
  List<StreamChannel> getPhe69Streams(String rawId) {
    final cleanId = rawId.replaceFirst('phe69:', '');
    return [
      StreamChannel(
        name: 'Phe69',
        title: 'Server #1 (Full HD M3U8 - Không quảng cáo)',
        url: '$baseUrl/phe69/hls/$cleanId/master.m3u8',
        headers: {},
      ),
    ];
  }

  // =========================================================================
  // 4. IPTV / TRUYỀN HÌNH TRỰC TUYẾN
  // =========================================================================

  Future<List<IptvChannelModel>> getIptvChannels({bool forceRefresh = false}) async {
    if (!forceRefresh) {
      final cached = _iptvChannelsCache;
      if (cached != null && DateTime.now().difference(cached.cachedAt).inSeconds < 45) {
        return cached.value;
      }
      if (_inFlightIptvChannels != null) return _inFlightIptvChannels!;
    }

    final future = _fetchIptvChannels(forceRefresh: forceRefresh);
    _inFlightIptvChannels = future;
    try {
      final result = await future;
      if (result.isNotEmpty) {
        _iptvChannelsCache = _TimedCacheEntry(result, DateTime.now());
      }
      return result;
    } finally {
      if (_inFlightIptvChannels == future) {
        _inFlightIptvChannels = null;
      }
    }
  }

  Future<List<IptvChannelModel>> _fetchIptvChannels({required bool forceRefresh}) async {
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final url = forceRefresh
        ? '$baseUrl/api/iptv/channels?forceRefresh=true&_t=$timestamp'
        : '$baseUrl/api/iptv/channels';

    try {
      final res = await _client.get(Uri.parse(url)).timeout(const Duration(seconds: 12));
      if (res.statusCode == 200) {
        return await compute(_parseIptvChannelsIsolate, res.bodyBytes);
      }
    } catch (_) {}
    return [];
  }

  Future<List<IptvSourceModel>> getIptvSources() async {
    final url = '$baseUrl/api/iptv/sources';
    try {
      final res = await _client.get(Uri.parse(url)).timeout(const Duration(seconds: 10));
      if (res.statusCode == 200) {
        final data = json.decode(utf8.decode(res.bodyBytes));
        if (data is List) {
          return data
              .whereType<Map>()
              .map<IptvSourceModel>((item) => IptvSourceModel.fromJson(Map<String, dynamic>.from(item)))
              .toList();
        }
      }
    } catch (_) {}
    return [];
  }

  // =========================================================================
  // 5. GOOGLE DRIVE (PUBLIC & PRIVATE FOLDERS)
  // =========================================================================

  /// Fetch configured Google Drive sources from server (optional filter by isPrivate)
  Future<List<GDriveSourceModel>> getGDriveSources({bool? isPrivate, bool forceRefresh = false}) async {
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    String url = '$baseUrl/api/gdrive/sources?_t=$timestamp';
    if (isPrivate != null) {
      url += '&isPrivate=$isPrivate';
    }
    if (forceRefresh) {
      url += '&forceRefresh=true';
    }
    try {
      final res = await _client.get(Uri.parse(url)).timeout(const Duration(seconds: 10));
      if (res.statusCode == 200) {
        final data = json.decode(utf8.decode(res.bodyBytes));
        if (data is List) {
          return data
              .whereType<Map>()
              .map<GDriveSourceModel>((item) => GDriveSourceModel.fromJson(Map<String, dynamic>.from(item)))
              .where((s) => s.enabled)
              .toList();
        }
      }
    } catch (_) {}
    return [];
  }

  /// Fetch folder contents (direct subfolders + videos + audios; omits 3x redundant recursive trees on TV)
  Future<GDriveFolderContentResult?> getGDriveFolderContents(String folderId, {bool forceRefresh = false}) async {
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final url = forceRefresh
        ? '$baseUrl/api/gdrive/folders/$folderId?directOnly=true&forceRefresh=true&_t=$timestamp'
        : '$baseUrl/api/gdrive/folders/$folderId?directOnly=true';
    try {
      final res = await _client.get(Uri.parse(url)).timeout(const Duration(seconds: 30));
      if (res.statusCode == 200) {
        return await compute(_parseGDriveFolderIsolate, res.bodyBytes);
      }
    } catch (_) {}
    return null;
  }

  /// Get direct stream URL with Range (HTTP 206) proxy & Hi-Res Lossless / 320k Compat support
  String getGDriveStreamUrl(String fileId, {String? fileName, String? audioQualityMode}) {
    if (fileName != null && fileName.trim().isNotEmpty) {
      final trimmed = fileName.trim();
      final safeName = Uri.encodeComponent(trimmed);
      final lower = trimmed.toLowerCase();

      if (audioQualityMode != null) {
        final mode = audioQualityMode == 'compat' ? 'compat' : 'hires';
        if (mode == 'compat') {
          const compatTranscodeExts = [
            '.flac', '.dsf', '.dff', '.m4a', '.alac', '.wav', '.ape', '.wv', '.wma', '.aif', '.aiff', '.ogg', '.opus',
          ];
          if (compatTranscodeExts.any((ext) => lower.endsWith(ext))) {
            return '$baseUrl/api/gdrive/stream/$fileId/$safeName.mp3?orig=$safeName&mode=compat';
          }
          return '$baseUrl/api/gdrive/stream/$fileId/$safeName?mode=compat';
        }

        // Hi-Res Lossless mode: expose native target container extension for each platform
        final isApple = !kIsWeb && (Platform.isIOS || Platform.isMacOS);
        if (isApple) {
          // Apple AVPlayer: FLAC/DSD/APE/WV -> Lossless ALAC (.m4a); M4A/WAV/AIFF -> direct bit-exact
          const appleLosslessExts = ['.flac', '.dsf', '.dff', '.ape', '.wv', '.alac', '.wma', '.ogg', '.opus'];
          if (appleLosslessExts.any((ext) => lower.endsWith(ext))) {
            return '$baseUrl/api/gdrive/stream/$fileId/$safeName.m4a?orig=$safeName&mode=hires';
          }
          return '$baseUrl/api/gdrive/stream/$fileId/$safeName?mode=hires';
        } else {
          // Android / Android TV (ExoPlayer): FLAC/WAV -> direct bit-exact; DSD/APE/WV/AIFF/ALAC -> Lossless FLAC
          const androidFlacExts = ['.dsf', '.dff', '.ape', '.wv', '.aif', '.aiff', '.alac'];
          if (androidFlacExts.any((ext) => lower.endsWith(ext))) {
            return '$baseUrl/api/gdrive/stream/$fileId/$safeName.flac?orig=$safeName&mode=hires';
          }
          return '$baseUrl/api/gdrive/stream/$fileId/$safeName?mode=hires';
        }
      }

      return '$baseUrl/api/gdrive/stream/$fileId/$safeName';
    }
    return '$baseUrl/api/gdrive/stream/$fileId';
  }

  /// Fire-and-forget next-track server pre-warming for gapless Hi-Res lossless transitions
  Future<void> prewarmGDriveAudio(String fileId, {String? fileName, String audioQualityMode = 'hires'}) async {
    try {
      final mode = audioQualityMode == 'compat' ? 'compat' : 'hires';
      final platform = (!kIsWeb && (Platform.isIOS || Platform.isMacOS)) ? 'apple' : 'android';
      final origPart = (fileName != null && fileName.trim().isNotEmpty)
          ? '&orig=${Uri.encodeComponent(fileName.trim())}'
          : '';
      final url = '$baseUrl/api/gdrive/prewarm/$fileId?mode=$mode&platform=$platform$origPart';
      await _client.post(Uri.parse(url)).timeout(const Duration(seconds: 4));
    } catch (_) {
      // Non-critical optimization: ignore network timeouts silently
    }
  }

  /// Get subtitle URL
  String getGDriveSubtitleUrl(String subtitleFileId) {
    return '$baseUrl/api/gdrive/subtitle/$subtitleFileId';
  }

  // =========================================================================
  // 6. TELEGRAM CHANNELS & VIDEOS
  // =========================================================================

  /// Fetch all configured Telegram sources from server
  Future<List<TelegramSourceModel>> getTelegramSources({bool forceRefresh = false}) async {
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final url = forceRefresh ? '$baseUrl/api/telegram/sources?_t=$timestamp' : '$baseUrl/api/telegram/sources';
    try {
      final res = await _client.get(Uri.parse(url)).timeout(const Duration(seconds: 10));
      if (res.statusCode == 200) {
        final data = json.decode(utf8.decode(res.bodyBytes));
        if (data is List) {
          return data
              .where((item) => item is Map<String, dynamic> || item is Map)
              .map<TelegramSourceModel>((item) => TelegramSourceModel.fromJson(Map<String, dynamic>.from(item as Map)))
              .where((s) => s.enabled)
              .toList();
        }
      }
    } catch (_) {}
    return [];
  }

  /// Fetch video messages from a Telegram channel (parsed in background isolate to prevent TV UI stall)
  Future<TelegramChannelVideosResult?> getTelegramVideos(
    String channelId, {
    bool forceRefresh = false,
    int limit = 600,
    int? page,
    int? pageSize,
    String? search,
  }) async {
    final timestamp = DateTime.now().millisecondsSinceEpoch;
    final encodedId = Uri.encodeComponent(channelId);
    final params = <String>[];
    if (forceRefresh) params.add('forceRefresh=true');
    if (page != null && pageSize != null) {
      params.add('page=$page');
      params.add('pageSize=$pageSize');
    } else {
      params.add('limit=$limit');
    }
    if (search != null && search.trim().isNotEmpty) {
      params.add('search=${Uri.encodeComponent(search.trim())}');
    }
    if (forceRefresh) params.add('_t=$timestamp');
    final url = '$baseUrl/api/telegram/channels/$encodedId/videos?${params.join('&')}';
    try {
      final res = await _client.get(Uri.parse(url)).timeout(const Duration(seconds: 30));
      if (res.statusCode == 200) {
        return await compute(_parseTelegramVideosIsolate, res.bodyBytes);
      }
    } catch (_) {}
    return null;
  }

  /// Get direct video stream URL with Range (HTTP 206) MTProto chunk proxy
  String getTelegramStreamUrl(String channelId, int messageId) {
    final encodedId = Uri.encodeComponent(channelId);
    return '$baseUrl/api/telegram/stream/$encodedId/$messageId';
  }

  /// Get video thumbnail URL from Telegram
  String getTelegramThumbUrl(String channelId, int messageId) {
    final encodedId = Uri.encodeComponent(channelId);
    return '$baseUrl/api/telegram/thumb/$encodedId/$messageId';
  }
}

