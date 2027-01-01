import 'dart:convert';

class LiveAnchorItem {
  final String roomId;

  final String avatar;

  final String userName;

  final bool liveStatus;

  /// Stable account identity used to open the profile page.
  final String secUid;

  /// Human readable Douyin ID shown on the profile page.
  final String uniqueId;

  /// Follower count as reported by the platform (may be a raw number or text).
  final String followers;

  /// Verification badge text, empty when the account is not verified.
  final String verifiedReason;

  LiveAnchorItem({
    required this.roomId,
    required this.avatar,
    required this.userName,
    required this.liveStatus,
    this.secUid = '',
    this.uniqueId = '',
    this.followers = '',
    this.verifiedReason = '',
  });

  /// Whether the anchor is broadcasting and can be opened as a live room.
  bool get isPlayable => liveStatus && roomId.isNotEmpty;

  /// Public Douyin profile page of the account, empty when unknown.
  String get profileUrl => secUid.isNotEmpty ? 'https://www.douyin.com/user/$secUid' : '';

  @override
  String toString() {
    return json.encode({
      "roomId": roomId,
      "avatar": avatar,
      "userName": userName,
      "liveStatus": liveStatus,
      if (secUid.isNotEmpty) "secUid": secUid,
      if (uniqueId.isNotEmpty) "uniqueId": uniqueId,
      if (followers.isNotEmpty) "followers": followers,
      if (verifiedReason.isNotEmpty) "verifiedReason": verifiedReason,
    });
  }
}
