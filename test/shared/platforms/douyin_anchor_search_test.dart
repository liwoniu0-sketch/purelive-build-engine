import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:pure_live/shared/platforms/douyin/douyin_search.dart';

Map<String, dynamic> _liveUser({
  String secUid = 'MS4wLjABAAAA-live-sec',
  int liveStatus = 1,
  String nickname = '正在直播的主播',
}) {
  return <String, dynamic>{
    'sec_uid': secUid,
    'uid': '10001',
    'unique_id': 'douyin_live',
    'nickname': nickname,
    'live_status': liveStatus,
    'follower_count': 123456,
    'custom_verify': '官方认证',
    'avatar_thumb': <String, dynamic>{
      'url_list': <String>['https://p3.douyinpic.com/avatar-live.jpeg'],
    },
    'room_data': jsonEncode(<String, dynamic>{
      'status': 2,
      'id_str': '7388888888888888888',
      'owner': <String, dynamic>{'web_rid': '987654321', 'nickname': nickname},
    }),
  };
}

void main() {
  group('抖音博主搜索解析', () {
    test('解析 user_list 中正在直播的博主，并取到 web_rid 与直播状态', () {
      final anchors = DouyinSearch.parseAnchorSearchPayloadForTesting(<String, dynamic>{
        'status_code': 0,
        'user_list': <dynamic>[
          <String, dynamic>{'user_info': _liveUser()},
        ],
      });

      expect(anchors, hasLength(1));
      final anchor = anchors.single;
      expect(anchor.userName, '正在直播的主播');
      expect(anchor.secUid, 'MS4wLjABAAAA-live-sec');
      expect(anchor.uniqueId, 'douyin_live');
      expect(anchor.avatar, 'https://p3.douyinpic.com/avatar-live.jpeg');
      expect(anchor.followers, '123456');
      expect(anchor.verifiedReason, '官方认证');
      expect(anchor.liveStatus, isTrue);
      expect(anchor.roomId, '987654321');
      expect(anchor.isPlayable, isTrue);
      expect(anchor.profileUrl, 'https://www.douyin.com/user/MS4wLjABAAAA-live-sec');
    });

    test('未开播的博主即使带有房间信息也不当作可播放直播间', () {
      final info = _liveUser(secUid: 'sec-offline', liveStatus: 0)..remove('room_data');
      final anchors = DouyinSearch.parseAnchorSearchPayloadForTesting(<String, dynamic>{
        'user_list': <dynamic>[
          <String, dynamic>{'user_info': info},
        ],
      });

      expect(anchors, hasLength(1));
      expect(anchors.single.liveStatus, isFalse);
      expect(anchors.single.roomId, isEmpty);
      expect(anchors.single.isPlayable, isFalse);
      expect(anchors.single.secUid, 'sec-offline');
    });

    test('live_status 缺失时按 room_data 的 status == 2 判断开播', () {
      final info = <String, dynamic>{
        'sec_uid': 'sec-room-status',
        'nickname': '无标志位',
        'room_data': <String, dynamic>{
          'status': 2,
          'owner': <String, dynamic>{'web_rid': '555666777'},
        },
      };
      final anchors = DouyinSearch.parseAnchorSearchPayloadForTesting(<String, dynamic>{
        'data': <dynamic>[
          <String, dynamic>{'user_info': info},
        ],
      });

      expect(anchors, hasLength(1));
      expect(anchors.single.liveStatus, isTrue);
      expect(anchors.single.roomId, '555666777');
    });

    test('没有 web_rid 时回退到房间 id_str', () {
      final info = <String, dynamic>{
        'sec_uid': 'sec-no-webrid',
        'nickname': '只有房间号',
        'live_status': 1,
        'room_data': <String, dynamic>{'status': 2, 'id_str': '7390000000000000001'},
      };
      final anchors = DouyinSearch.parseAnchorSearchPayloadForTesting(<String, dynamic>{
        'user_list': <dynamic>[
          <String, dynamic>{'user_info': info},
        ],
      });

      expect(anchors.single.roomId, '7390000000000000001');
    });

    test('room_data 是损坏的 JSON 字符串时不崩溃，只按 live_status 处理', () {
      final info = <String, dynamic>{
        'sec_uid': 'sec-broken-room',
        'nickname': '损坏数据',
        'live_status': 1,
        'room_data': '{not-json',
        'web_rid': '123123123',
      };
      final anchors = DouyinSearch.parseAnchorSearchPayloadForTesting(<String, dynamic>{
        'user_list': <dynamic>[
          <String, dynamic>{'user_info': info},
        ],
      });

      expect(anchors, hasLength(1));
      expect(anchors.single.liveStatus, isTrue);
      expect(anchors.single.roomId, '123123123');
    });

    test('同一博主出现多次只保留一条', () {
      final anchors = DouyinSearch.parseAnchorSearchPayloadForTesting(<String, dynamic>{
        'user_list': <dynamic>[
          <String, dynamic>{'user_info': _liveUser(secUid: 'sec-dup')},
          <String, dynamic>{'user_info': _liveUser(secUid: 'sec-dup', nickname: '重复出现')},
          <String, dynamic>{'user_info': _liveUser(secUid: 'sec-other')},
        ],
      });

      expect(anchors, hasLength(2));
      expect(anchors.first.secUid, 'sec-dup');
      expect(anchors.first.userName, '正在直播的主播');
      expect(anchors.last.secUid, 'sec-other');
    });

    test('跳过空条目和缺少身份信息的条目', () {
      final anchors = DouyinSearch.parseAnchorSearchPayloadForTesting(<String, dynamic>{
        'user_list': <dynamic>[
          null,
          'not-a-map',
          <String, dynamic>{
            'user_info': <String, dynamic>{'avatar_thumb': <String, dynamic>{}},
          },
          <String, dynamic>{'user_info': _liveUser()},
        ],
      });

      expect(anchors, hasLength(1));
      expect(anchors.single.secUid, 'MS4wLjABAAAA-live-sec');
    });

    test('非 Map 或缺少列表的响应返回空列表', () {
      expect(DouyinSearch.parseAnchorSearchPayloadForTesting(null), isEmpty);
      expect(DouyinSearch.parseAnchorSearchPayloadForTesting('oops'), isEmpty);
      expect(DouyinSearch.parseAnchorSearchPayloadForTesting(<String, dynamic>{'status_code': 0}), isEmpty);
      expect(DouyinSearch.parseAnchorSearchPayloadForTesting(<String, dynamic>{'user_list': 'oops'}), isEmpty);
    });

    test('只有 sec_uid 时用 sec_uid 作为展示名', () {
      final anchors = DouyinSearch.parseAnchorSearchPayloadForTesting(<String, dynamic>{
        'user_list': <dynamic>[
          <String, dynamic>{
            'user_info': <String, dynamic>{'sec_uid': 'only-sec', 'live_status': 0},
          },
        ],
      });

      expect(anchors.single.userName, 'only-sec');
      expect(anchors.single.avatar, isEmpty);
      expect(anchors.single.followers, isEmpty);
      expect(anchors.single.verifiedReason, isEmpty);
    });
  });
}
