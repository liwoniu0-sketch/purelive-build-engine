import 'dart:convert';

import 'package:pure_live/core/index.dart';
import 'package:pure_live/core/logging/core_log.dart';
import 'package:pure_live/core/network/http_client.dart';
import 'package:pure_live/shared/platforms/douyin/douyin_audience.dart';
import 'package:pure_live/core/config/cookie_settings_controller.dart';
import 'package:pure_live/core/consts/platform_ids.dart';
import 'package:pure_live/core/models/live_anchor_item.dart';

import 'douyin_utils.dart';

class DouyinSearch {
  static const String host = 'https://live.douyin.com';
  static const String userAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36';

  static const Map<String, dynamic> defaultHeaders = {
    'User-Agent': userAgent,
    'Accept': 'application/json, text/plain, */*',
    'Accept-Language': 'zh-CN,zh;q=0.9',
  };

  static String _cookie = '';
  static Future<String>? _cookieRequest;
  static String _configuredCookieSnapshot = '';

  static Future<String> _getCookie() async {
    if (_cookie.isNotEmpty) {
      return _cookie;
    }

    final configuredCookie = CookieSettingsController.to.douyinCookie.v.trim();

    if (configuredCookie.isNotEmpty) {
      _configuredCookieSnapshot = configuredCookie;
      _cookie = configuredCookie;
      return _cookie;
    }

    // A user may clear or replace the account cookie while the process stays
    // alive. Do not keep searching with the old authenticated session.
    if (_configuredCookieSnapshot.isNotEmpty) {
      _configuredCookieSnapshot = '';
      _cookie = '';
    }

    try {
      final cookie = await (_cookieRequest ??= _fetchCookie());
      _cookieRequest = null;

      if (cookie.isNotEmpty) {
        _cookie = cookie;
      }

      return _cookie;
    } catch (e) {
      _cookieRequest = null;
      CoreLog.error(e);
      return '';
    }
  }

  static Future<String> _fetchCookie() async {
    try {
      final response = await HttpClient.instance.get(
        host,
        queryParameters: const {'from_nav': '1'},
        header: defaultHeaders,
      );

      final setCookieValues = response.headers.map['set-cookie'] ?? const <String>[];

      final cookies = <String>[];

      for (final value in setCookieValues) {
        final cookie = value.split(';').first.trim();

        if (cookie.startsWith('ttwid=') || cookie.startsWith('UIFID_TEMP=')) {
          cookies.add(cookie);
        }
      }

      return cookies.join('; ');
    } catch (e) {
      CoreLog.error(e);
      return '';
    }
  }

  static Future<Map<String, dynamic>> _getHeaders(String keyword, {String type = 'live'}) async {
    final cookie = await _getCookie();
    final query = type == 'live' ? 'source=switch_tab&type=live' : 'type=$type';

    return {
      ...defaultHeaders,
      'Referer': 'https://www.douyin.com/search/${Uri.encodeComponent(keyword)}?$query',
      'Origin': 'https://www.douyin.com',
      'Sec-Fetch-Dest': 'empty',
      'Sec-Fetch-Mode': 'cors',
      'Sec-Fetch-Site': 'same-origin',
      if (cookie.isNotEmpty) 'Cookie': cookie,
    };
  }

  static String _firstNonEmpty(List<dynamic> values) {
    for (final value in values) {
      if (value == null) continue;

      final text = value.toString();

      if (text.isNotEmpty) {
        return text;
      }
    }

    return '';
  }

  static Map<String, dynamic>? _asMap(dynamic value) {
    if (value is Map<String, dynamic>) {
      return value;
    }

    if (value is Map) {
      return Map<String, dynamic>.from(value);
    }

    return null;
  }

  static dynamic _mapValue(dynamic value, String key) {
    final map = _asMap(value);
    return map?[key];
  }

  static Map<String, dynamic>? _parseRawLiveData(dynamic item) {
    final itemMap = _asMap(item);

    if (itemMap == null) {
      return null;
    }

    final candidates = <dynamic>[
      _mapValue(_mapValue(itemMap, 'lives'), 'rawdata'),
      _mapValue(_mapValue(itemMap, 'lives'), 'raw_data'),
      _mapValue(_mapValue(itemMap, 'live'), 'rawdata'),
      _mapValue(_mapValue(itemMap, 'live_info'), 'rawdata'),
      _mapValue(_mapValue(_mapValue(itemMap, 'aweme_info'), 'live_info'), 'rawdata'),
      _mapValue(_mapValue(itemMap, 'data'), 'rawdata'),
      itemMap['rawdata'],
      itemMap['lives'],
      itemMap['live'],
      itemMap['live_info'],
      _mapValue(_mapValue(itemMap, 'aweme_info'), 'live_info'),
      itemMap['aweme_info'],
      itemMap['data'],
      itemMap,
    ];

    for (final candidate in candidates) {
      if (candidate is String) {
        try {
          final decoded = jsonDecode(candidate);

          if (decoded is Map) {
            return Map<String, dynamic>.from(decoded);
          }
        } catch (_) {}
      } else {
        final map = _asMap(candidate);

        if (map != null) {
          return map;
        }
      }
    }

    return null;
  }

  static LiveRoom? _normalizeSearchItem(Map<String, dynamic>? raw, {Map<String, dynamic>? fallback}) {
    if (raw == null) {
      return null;
    }

    fallback ??= {};

    final room = _asMap(raw['room']) ?? {};
    final owner = _asMap(raw['owner']) ?? {};
    final roomOwner = _asMap(room['owner']) ?? {};

    final roomId = _firstNonEmpty([
      raw['id_str'],
      raw['room_id_str'],
      room['id_str'],
      room['id'],
      raw['room_id'],
      raw['roomId'],
    ]);

    if (roomId.isEmpty) {
      return null;
    }

    final webRid = _firstNonEmpty([owner['web_rid'], raw['web_rid'], roomOwner['web_rid']]);

    final nickname = _firstNonEmpty([owner['nickname'], raw['nickname'], roomOwner['nickname'], fallback['nickname']]);

    final title = _firstNonEmpty([raw['title'], room['title'], fallback['title'], nickname]);

    final cover = _asMap(raw['cover']);
    final roomCover = _asMap(room['cover']);
    final avatarLarge = _asMap(owner['avatar_large']);
    final avatarThumb = _asMap(owner['avatar_thumb']);

    final coverList = roomCover?['url_list'];
    final rawCoverList = cover?['url_list'];
    final avatarList = avatarLarge?['url_list'];
    final avatarThumbList = avatarThumb?['url_list'];

    String getFirstUrl(dynamic value) {
      if (value is List && value.isNotEmpty) {
        return value.first?.toString() ?? '';
      }

      return '';
    }

    final pic = _firstNonEmpty([
      getFirstUrl(avatarList),
      getFirstUrl(rawCoverList),
      getFirstUrl(coverList),
      raw['cover_url'],
    ]);

    final roomOnline = douyinOnlineViewers(room);
    final onlineViewers = roomOnline.isNotEmpty ? roomOnline : douyinOnlineViewers(raw);
    final roomTotal = douyinTotalViewers(room);
    final totalViewers = roomTotal.isNotEmpty ? roomTotal : douyinTotalViewers(raw);
    final nativeAudience = totalViewers.isNotEmpty ? totalViewers : onlineViewers;

    String? tagText;

    final partitionRoadMap = room['partition_road_map'];

    if (partitionRoadMap is List && partitionRoadMap.isNotEmpty) {
      final firstPartition = _asMap(partitionRoadMap.first);

      tagText = firstPartition?['title']?.toString();
    }

    tagText = _firstNonEmpty([raw['video_feed_tag'], tagText, _mapValue(raw['partition'], 'title'), fallback['tag']]);

    final status =
        (raw['status'] is num ? (raw['status'] as num).toInt() : int.tryParse(raw['status']?.toString() ?? '') ?? 0) ==
        2;

    // Keep a deterministic identity. A millisecond timestamp produced invalid
    // room links, changed between refreshes and could collide for adjacent
    // results. The internal room id is a stable fallback when web_rid is absent.
    final realWebRid = webRid.isNotEmpty ? webRid : roomId;

    final avatar = _firstNonEmpty([getFirstUrl(avatarThumbList), getFirstUrl(avatarList)]);

    return LiveRoom(
      roomId: realWebRid,
      title: title,
      cover: pic,
      nick: nickname.isNotEmpty ? nickname : '抖音直播',
      avatar: avatar,
      platform: PlatformIds.douyin,
      area: tagText,
      status: status,
      liveStatus: status ? LiveStatus.live : LiveStatus.offline,
      watching: nativeAudience,
      totalViewers: totalViewers,
      onlineViewers: onlineViewers,
      audienceMetricType: totalViewers.isNotEmpty ? AudienceMetricType.totalViewers : AudienceMetricType.onlineViewers,
      link: 'https://live.douyin.com/$realWebRid',
    );
  }

  static List<LiveRoom> _extractSearchVideos(dynamic payload) {
    if (payload is! List) {
      return [];
    }

    final result = <LiveRoom>[];
    final seen = <String>{};

    for (final item in payload) {
      final raw = _parseRawLiveData(item);

      final itemMap = _asMap(item) ?? {};

      final room = _normalizeSearchItem(
        raw,
        fallback: {
          'nickname': itemMap['nickname'],
          'title': itemMap['title'] ?? itemMap['desc'],
          'tag': itemMap['search_keyword'],
        },
      );

      if (room == null) {
        continue;
      }

      if (seen.contains(room.roomId)) {
        continue;
      }

      seen.add(room.roomId!);
      result.add(room);
    }

    return result;
  }

  @visibleForTesting
  static List<LiveRoom> parseSearchPayloadForTesting(dynamic payload) => _extractSearchVideos(payload);

  static String _firstUrl(dynamic value) {
    if (value is List && value.isNotEmpty) {
      return value.first?.toString() ?? '';
    }

    return '';
  }

  /// Whether a Douyin anchor profile indicates an active broadcast.
  ///
  /// `live_status` is the stable flag (1 = live). `room_data` is a JSON string
  /// describing the current room; its `status == 2` means broadcasting and can
  /// be used when the flag is absent.
  static bool _anchorIsLive(Map<String, dynamic> info) {
    final liveStatus = info['live_status'] ?? info['liveStatus'];

    if (liveStatus != null) {
      final parsed = liveStatus is bool
          ? (liveStatus ? 1 : 0)
          : int.tryParse(liveStatus.toString()) ?? (liveStatus.toString().toLowerCase() == 'true' ? 1 : 0);

      if (parsed == 1) {
        return true;
      }

      if (parsed == 0) {
        return false;
      }
    }

    final roomData = _roomData(info);

    if (roomData == null) {
      return false;
    }

    return int.tryParse(roomData['status']?.toString() ?? '') == 2;
  }

  /// `room_data` is normally a JSON string, but tolerate an already-decoded
  /// object as well so the live flag can still be derived.
  static Map<String, dynamic>? _roomData(Map<String, dynamic> info) {
    final raw = info['room_data'];

    if (raw is String) {
      final text = raw.trim();

      if (text.isEmpty) {
        return null;
      }

      try {
        return _asMap(jsonDecode(text));
      } catch (_) {
        return null;
      }
    }

    return _asMap(raw);
  }

  static int _toInt(dynamic value) {
    if (value is int) return value;

    if (value is num) return value.toInt();

    return int.tryParse(value?.toString() ?? '') ?? 0;
  }

  /// Resolves the playable room identity for an anchor.
  ///
  /// Prefers the permanent `web_rid` (on the profile or the live room owner),
  /// then a room id that is long enough to be routed as an internal room id.
  static String _anchorRoomId(Map<String, dynamic> info, {bool live = false}) {
    if (!live) {
      return '';
    }

    final roomData = _roomData(info);

    if (roomData != null) {
      final owner = _asMap(roomData['owner']);
      final webRid = _firstNonEmpty([owner?['web_rid'], roomData['web_rid']]);

      if (webRid.isNotEmpty) {
        return webRid;
      }

      final roomId = _firstNonEmpty([roomData['id_str'], roomData['id']]);
      final status = _toInt(roomData['status']);

      if (roomId.isNotEmpty && roomId != '0' && (status == 0 || status == 2)) {
        return roomId;
      }
    }

    final webRid = _firstNonEmpty([info['web_rid_str'], info['web_rid']]);

    if (webRid.isNotEmpty) {
      return webRid;
    }

    final roomId = _firstNonEmpty([info['room_id_str'], info['room_id']]);

    if (roomId.isEmpty || roomId == '0') {
      return '';
    }

    return roomId;
  }

  static LiveAnchorItem? _normalizeAnchorItem(dynamic raw) {
    final entry = _asMap(raw);

    if (entry == null) {
      return null;
    }

    final info = _asMap(entry['user_info']) ?? entry;

    final secUid = _firstNonEmpty([info['sec_uid'], info['secUid']]);
    final uid = _firstNonEmpty([info['uid'], info['id']]);
    final uniqueId = _firstNonEmpty([info['unique_id'], info['short_id']]);
    final nickname = _firstNonEmpty([info['nickname']]);

    if (secUid.isEmpty && uid.isEmpty && nickname.isEmpty) {
      return null;
    }

    final live = _anchorIsLive(info);
    final avatar = _firstNonEmpty([
      _firstUrl(_mapValue(info['avatar_thumb'], 'url_list')),
      _firstUrl(_mapValue(info['avatar_medium'], 'url_list')),
      _firstUrl(_mapValue(info['avatar_larger'], 'url_list')),
      info['avatar']?.toString() ?? '',
    ]);
    final followers = _firstNonEmpty([info['follower_count'], info['follower_count_str']]);
    final verified = _firstNonEmpty([info['custom_verify'], info['enterprise_verify_reason']]);

    return LiveAnchorItem(
      roomId: _anchorRoomId(info, live: live),
      avatar: avatar,
      userName: nickname.isNotEmpty ? nickname : (uniqueId.isNotEmpty ? uniqueId : secUid),
      liveStatus: live,
      secUid: secUid,
      uniqueId: uniqueId,
      followers: followers,
      verifiedReason: verified,
    );
  }

  static List<LiveAnchorItem> _extractSearchAnchors(dynamic payload) {
    final root = _asMap(payload);

    if (root == null) {
      return [];
    }

    final result = <LiveAnchorItem>[];
    final seen = <String>{};
    final candidates = <dynamic>[
      ...?(root['user_list'] is List ? root['user_list'] as List : null),
      ...?(root['data'] is List ? root['data'] as List : null),
    ];

    for (final item in candidates) {
      final anchor = _normalizeAnchorItem(item);

      if (anchor == null) {
        continue;
      }

      final key = anchor.secUid.isNotEmpty
          ? anchor.secUid
          : (anchor.uniqueId.isNotEmpty ? anchor.uniqueId : anchor.userName);

      if (key.isEmpty || !seen.add(key)) {
        continue;
      }

      result.add(anchor);
    }

    return result;
  }

  @visibleForTesting
  static List<LiveAnchorItem> parseAnchorSearchPayloadForTesting(dynamic payload) => _extractSearchAnchors(payload);

  static Future<List<LiveAnchorItem>> _searchAnchorsByApi(
    String keyword,
    int page,
    int pageSize, {
    required String channel,
    required String source,
  }) async {
    final count = pageSize.clamp(1, 50).toInt();
    final offset = count * (page - 1);
    final headers = await _getHeaders(keyword, type: 'user');

    final params = {
      'device_platform': 'webapp',
      'aid': '6383',
      'channel': 'channel_pc_web',
      'search_channel': channel,
      'keyword': keyword,
      'search_source': source,
      'query_correct_type': '1',
      'is_filter_search': '0',
      'from_group_id': '',
      'disable_rs': '0',
      'offset': offset.toString(),
      'count': count.toString(),
      'need_filter_settings': offset == 0 ? '1' : '0',
      'list_type': 'single',
      'pc_search_top_1_params': '{"enable_ai_search_top_1":1}',
      'version_code': '170400',
      'version_name': '17.4.0',
      'cookie_enabled': 'true',
      'screen_width': '1920',
      'screen_height': '1080',
      'browser_language': 'zh-CN',
      'browser_platform': 'Win32',
      'browser_name': 'Chrome',
      'browser_version': '120.0.0.0',
      'browser_online': 'true',
      'engine_name': 'Blink',
      'os_name': 'Windows',
      'os_version': '10',
      'platform': 'PC',
    };

    final result = await HttpClient.instance.getJson(
      'https://www.douyin.com/aweme/v1/web/discover/search/',
      queryParameters: params,
      header: headers,
    );

    final map = _asMap(result);

    if (map == null || map['status_code'] != 0) {
      return [];
    }

    return _extractSearchAnchors(map);
  }

  /// Searches Douyin accounts and returns the accounts with their live state.
  ///
  /// Uses the dedicated discover endpoint with `aweme_user_web` and falls back
  /// to `aweme_user_search` when the first channel yields nothing.
  static Future<List<LiveAnchorItem>> searchAnchors(String keyword, {int page = 1, int pageSize = 30}) async {
    final kw = keyword.trim();
    final normalizedPage = page < 1 ? 1 : page;
    final normalizedPageSize = pageSize.clamp(1, 50).toInt();

    if (kw.isEmpty) {
      return [];
    }

    Object? lastError;

    for (final channel in const ['aweme_user_web', 'aweme_user_search']) {
      try {
        final result = await _searchAnchorsByApi(
          kw,
          normalizedPage,
          normalizedPageSize,
          channel: channel,
          source: 'normal_search',
        );

        if (result.isNotEmpty || channel == 'aweme_user_search') {
          return result;
        }

        lastError = null;
      } catch (e) {
        lastError = e;
        CoreLog.error(e);
      }
    }

    if (lastError != null) {
      throw Exception(lastError);
    }

    return [];
  }

  static Future<List<LiveRoom>> _searchByLiveApi(String keyword, int page, int pageSize) async {
    final count = pageSize.clamp(1, 50).toInt();
    final offset = count * (page - 1);

    final headers = await _getHeaders(keyword);

    final params = {
      'device_platform': 'webapp',
      'aid': '6383',
      'channel': 'channel_pc_web',
      'search_channel': 'aweme_live',
      'search_source': 'switch_tab',
      'query_correct_type': '1',
      'need_filter_settings': '1',
      'list_type': 'single',
      'keyword': keyword,
      'offset': offset.toString(),
      'count': count.toString(),
      'os_version': '10',
    };

    // 关键修复：抖音搜索接口同样要求 a_bogus/msToken 签名，裸请求会被静默拒绝。
    // 复用与房间详情相同的签名工具生成完整签名 URL。
    final signedUrl = DouyinUtils.buildRequestUrl('https://www.douyin.com/aweme/v1/web/live/search/', params);
    final result = await HttpClient.instance.getJson(signedUrl, header: headers);

    if (result is! Map || result['status_code'] != 0) return [];
    return _extractSearchVideos(result['data']);
  }

  static Future<List<LiveRoom>> _searchByGeneralApi(String keyword, int page, int pageSize) async {
    final count = pageSize.clamp(1, 50).toInt();
    final offset = count * (page - 1);

    final headers = await _getHeaders(keyword);

    final params = {
      'device_platform': 'webapp',
      'aid': '6383',
      'channel': 'channel_pc_web',
      'search_channel': 'aweme_live',
      'keyword': keyword,
      'offset': offset.toString(),
      'count': count.toString(),
      'os_version': '10',
    };

    final signedUrl = DouyinUtils.buildRequestUrl('https://www.douyin.com/aweme/v1/web/general/search/stream/', params);
    final result = await HttpClient.instance.getJson(signedUrl, header: headers);

    if (result is! Map || result['status_code'] != 0) return [];
    return _extractSearchVideos(result['data']);
  }

  static Future<List<LiveRoom>> _searchByPartition(String keyword, int page, int pageSize) async {
    final headers = await _getHeaders(keyword);

    final signedUrl = DouyinUtils.buildRequestUrl('https://live.douyin.com/webcast/web/partition/search/', {
      'keyword': keyword,
      'aid': '6383',
    });
    final result = await HttpClient.instance.getJson(signedUrl, header: headers);

    if (result is! Map) return <LiveRoom>[];
    final data = _asMap(result['data']);

    final partitions = data?['SearchResult'];

    if (partitions is! List || partitions.isEmpty) {
      return [];
    }

    final merged = <LiveRoom>[];
    final seen = <String>{};

    for (var i = 0; i < partitions.length && i < 3; i++) {
      final partitionItem = _asMap(partitions[i]);

      if (partitionItem == null) {
        continue;
      }

      final partition = _asMap(partitionItem['partition']);

      if (partition == null) {
        continue;
      }

      final partitionId = partition['id_str']?.toString();
      final partitionType = partition['type'];

      if (partitionId == null || partitionId.isEmpty || partitionType == null) {
        continue;
      }

      try {
        final rooms = await _getPartitionRooms(partitionId, partitionType.toString(), page: page, pageSize: pageSize);

        for (final room in rooms) {
          if (seen.contains(room.roomId)) {
            continue;
          }

          seen.add(room.roomId!);

          if (room.area == null || room.area!.isEmpty) {
            merged.add(room.copyWith(area: partition['title']?.toString() ?? keyword));
          } else {
            merged.add(room);
          }

          if (merged.length >= pageSize) {
            return merged;
          }
        }
      } catch (e) {
        CoreLog.error(e);
      }
    }

    return merged;
  }

  static Future<List<LiveRoom>> _getPartitionRooms(
    String partition,
    String partitionType, {
    required int page,
    required int pageSize,
  }) async {
    final count = pageSize.clamp(1, 50).toInt();
    final params = {
      'aid': '6383',
      'app_name': 'douyin_web',
      'live_id': '1',
      'device_platform': 'web',
      'language': 'zh-CN',
      'browser_language': 'zh-CN',
      'browser_platform': 'Win32',
      'browser_name': 'Chrome',
      'browser_version': '120.0.0.0',
      'partition': partition,
      'partition_type': partitionType,
      'count': count.toString(),
      'offset': ((page - 1) * count).toString(),
      'cookie_enabled': 'true',
      'screen_width': '1920',
      'screen_height': '1080',
    };

    final headers = await _getHeaders('');

    final urls = [
      'https://live.douyin.com/webcast/web/partition/detail/room/v2/',
      'https://webcast.amemv.com/webcast/web/partition/detail/room/v2/',
    ];

    for (final url in urls) {
      try {
        final result = await HttpClient.instance.getJson(url, queryParameters: params, header: headers);

        if (result['status_code'] != 0) {
          continue;
        }

        final data = _asMap(result['data']);
        final list = data?['data'];

        if (list is! List || list.isEmpty) {
          continue;
        }

        final rooms = <LiveRoom>[];

        for (final item in list) {
          final itemMap = _asMap(item);

          if (itemMap == null) {
            continue;
          }

          final room = _asMap(itemMap['room']);

          if (room == null) {
            continue;
          }

          final owner = _asMap(room['owner']) ?? {};
          final cover = _asMap(room['cover']) ?? {};
          final avatar = _asMap(owner['avatar_thumb']) ?? {};
          final coverList = cover['url_list'];
          final avatarList = avatar['url_list'];

          final coverUrl = coverList is List && coverList.isNotEmpty ? coverList.first.toString() : '';

          final avatarUrl = avatarList is List && avatarList.isNotEmpty ? avatarList.first.toString() : '';

          final webRid = _firstNonEmpty([itemMap['web_rid'], owner['web_rid']]);

          final roomId = room['id_str']?.toString();

          if (roomId == null || roomId.isEmpty) {
            continue;
          }

          final rid = webRid.isNotEmpty ? webRid : roomId;

          final totalViewers = douyinTotalViewers(room);
          final onlineViewers = douyinOnlineViewers(room);
          final nativeAudience = totalViewers.isNotEmpty ? totalViewers : onlineViewers;

          rooms.add(
            LiveRoom(
              roomId: rid,
              title: room['title']?.toString() ?? '',
              cover: coverUrl,
              nick: owner['nickname']?.toString() ?? '',
              avatar: avatarUrl,
              platform: PlatformIds.douyin,
              area: itemMap['tag_name']?.toString() ?? '',
              status: true,
              liveStatus: LiveStatus.live,
              watching: nativeAudience,
              totalViewers: totalViewers,
              onlineViewers: onlineViewers,
              audienceMetricType: totalViewers.isNotEmpty
                  ? AudienceMetricType.totalViewers
                  : AudienceMetricType.onlineViewers,
              link: 'https://live.douyin.com/$rid',
            ),
          );
        }

        return rooms;
      } catch (e) {
        CoreLog.error(e);
      }
    }

    return [];
  }

  static Future<List<LiveRoom>> search(String keyword, {int page = 1, int pageSize = 30}) async {
    final kw = keyword.trim();
    final normalizedPage = page < 1 ? 1 : page;
    final normalizedPageSize = pageSize.clamp(1, 50).toInt();

    if (kw.isEmpty) {
      return [];
    }

    try {
      try {
        final result = await _searchByLiveApi(kw, normalizedPage, normalizedPageSize);

        if (result.isNotEmpty) {
          return result;
        }
      } catch (e) {
        CoreLog.error(e);
      }

      try {
        final result = await _searchByGeneralApi(kw, normalizedPage, normalizedPageSize);

        if (result.isNotEmpty) {
          return result;
        }
      } catch (e) {
        CoreLog.error(e);
      }

      return await _searchByPartition(kw, normalizedPage, normalizedPageSize);
    } catch (e) {
      CoreLog.error(e);
      return [];
    }
  }
}
