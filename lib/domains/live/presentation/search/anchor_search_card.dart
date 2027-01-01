import 'package:pure_live/core/index.dart';
import 'package:pure_live/core/models/live_anchor_item.dart';
import 'package:pure_live/core/widgets/common_avatar.dart';

/// One account result in the anchor mode of the search page.
///
/// Mirrors the information hierarchy of [RoomCard] (avatar, name, secondary
/// line, trailing badge) so both result modes feel like the same list.
class AnchorSearchCard extends StatelessWidget {
  const AnchorSearchCard({super.key, required this.anchor, required this.onTap, this.dense = true});

  final LiveAnchorItem anchor;
  final VoidCallback onTap;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final secondary = [
      if (anchor.uniqueId.isNotEmpty) i18n('search_anchor_douyin_id', args: {'id': anchor.uniqueId}),
      if (anchor.followers.isNotEmpty) '${i18n('audience_followers')} ${readableCount(anchor.followers)}',
    ].join(' · ');
    final live = anchor.liveStatus;

    return Card(
      margin: EdgeInsets.zero,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(dense ? 14 : 20)),
      color: isDark ? Colors.grey[900] : Colors.white,
      child: InkWell(
        borderRadius: BorderRadius.circular(dense ? 14 : 20),
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: dense ? 10 : 12, vertical: dense ? 8 : 10),
          child: Row(
            children: [
              CommonAvatar(
                avatarUrl: anchor.avatar,
                fallbackName: anchor.userName,
                dense: dense,
                radius: dense ? 20 : 24,
              ),
              SizedBox(width: dense ? 10 : 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            anchor.userName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: (dense ? AppTextStyles.t13 : AppTextStyles.t15).copyWith(
                              fontWeight: FontWeight.w600,
                              color: isDark ? Colors.white : Colors.black87,
                            ),
                          ),
                        ),
                        if (anchor.verifiedReason.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(left: 4),
                            child: Icon(
                              Icons.verified_rounded,
                              size: dense ? 14 : 16,
                              color: theme.colorScheme.primary,
                            ),
                          ),
                      ],
                    ),
                    if (secondary.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          secondary,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: (dense ? AppTextStyles.t12 : AppTextStyles.t13).copyWith(
                            fontWeight: FontWeight.w500,
                            color: isDark ? Colors.grey[400] : Colors.grey[700],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: EdgeInsets.symmetric(horizontal: dense ? 8 : 10, vertical: dense ? 4 : 5),
                decoration: BoxDecoration(
                  color: live ? theme.colorScheme.error : theme.colorScheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.circle,
                      size: dense ? 7 : 8,
                      color: live ? Colors.white : theme.colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      live ? i18n('live') : i18n('search_anchor_offline'),
                      style: AppTextStyles.t11.copyWith(
                        fontWeight: FontWeight.w600,
                        color: live ? Colors.white : theme.colorScheme.onSurfaceVariant,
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
}
