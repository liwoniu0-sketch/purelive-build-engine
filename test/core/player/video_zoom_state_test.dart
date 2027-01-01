import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pure_live/core/player/models/video_zoom_state.dart';

void main() {
  const surface = Size(800, 600);
  const centre = Offset(400, 300);

  group('画面缩放状态', () {
    test('初始状态不是放大，也不会显示放大标记', () {
      expect(VideoZoomState.identity.isZoomed, isFalse);
      expect(VideoZoomState.identity.clampedScale, 1.0);
    });

    test('围绕中心放大时画面不动，只变大', () {
      final zoomed = VideoZoomState.identity.scaleBy(2.0, centre, viewportSize: surface);
      expect(zoomed.scale, closeTo(2.0, 1e-9));
      expect(zoomed.offset, Offset.zero);
      expect(zoomed.isZoomed, isTrue);
    });

    test('以手指位置为焦点放大时，焦点下的画面内容留在原地', () {
      const focal = Offset(600, 200);
      final zoomed = VideoZoomState.identity.scaleBy(2.0, focal, viewportSize: surface);
      // 画布点 q 在缩放后的位置：centre + scale * (q - centre) + offset。
      final underFingersAfter = centre + (focal - centre) * zoomed.scale + zoomed.offset;
      expect(underFingersAfter.dx, closeTo(focal.dx, 1e-9));
      expect(underFingersAfter.dy, closeTo(focal.dy, 1e-9));
    });

    test('连续两次捏合等价于一次总倍率', () {
      const focal = Offset(250, 420);
      final stepwise = VideoZoomState.identity
          .scaleBy(1.5, focal, viewportSize: surface)
          .scaleBy(2.0, focal, viewportSize: surface);
      final single = VideoZoomState.identity.scaleBy(3.0, focal, viewportSize: surface);
      expect(stepwise.scale, closeTo(single.scale, 1e-9));
      expect(stepwise.offset.dx, closeTo(single.offset.dx, 1e-9));
      expect(stepwise.offset.dy, closeTo(single.offset.dy, 1e-9));
    });

    test('放大倍数夹在 1 到 4 之间', () {
      var state = VideoZoomState.identity;
      for (var i = 0; i < 20; i++) {
        state = state.scaleBy(1.5, centre, viewportSize: surface);
      }
      expect(state.scale, VideoZoomState.maxScale);
      final shrunk = state.scaleBy(0.01, centre, viewportSize: surface);
      expect(shrunk, VideoZoomState.identity);
    });

    test('非法倍率不会破坏状态', () {
      final state = VideoZoomState.identity.scaleBy(double.nan, centre, viewportSize: surface);
      expect(state, VideoZoomState.identity);
      expect(VideoZoomState.identity.scaleBy(0, centre).scale, 1.0);
      expect(VideoZoomState.identity.scaleBy(-2, centre).scale, 1.0);
    });

    test('缩小时回到 1 倍会自动清掉平移，避免画面残留偏移', () {
      final zoomed = VideoZoomState.identity.scaleBy(2.0, const Offset(600, 200), viewportSize: surface);
      final back = zoomed.scaleBy(0.5, centre, viewportSize: surface);
      expect(back, VideoZoomState.identity);
      expect(back.offset, Offset.zero);
    });

    test('平移被限制在放大后的画面边缘内', () {
      final zoomed = VideoZoomState.identity.scaleBy(2.0, centre, viewportSize: surface);
      final far = zoomed.panBy(const Offset(10000, -10000), viewportSize: surface);
      // scale 2 时，每个方向最多能移动 (2-1) * 边长 / 2。
      expect(far.offset.dx, closeTo(400, 1e-9));
      expect(far.offset.dy, closeTo(-300, 1e-9));
    });

    test('未放大时平移无效', () {
      final state = VideoZoomState.identity.panBy(const Offset(30, 40), viewportSize: surface);
      expect(state, VideoZoomState.identity);
    });

    test('重置回到原始状态', () {
      final zoomed = VideoZoomState.identity.scaleBy(3.0, const Offset(100, 100), viewportSize: surface);
      expect(zoomed.reset(), VideoZoomState.identity);
    });

    test('zoomTo 与 scaleBy 到达同一倍率时结果一致', () {
      const focal = Offset(320, 480);
      final byScale = VideoZoomState.identity.scaleBy(2.5, focal, viewportSize: surface);
      final byTarget = VideoZoomState.identity.zoomTo(2.5, focal, viewportSize: surface);
      expect(byTarget.scale, closeTo(byScale.scale, 1e-9));
      expect(byTarget.offset, byScale.offset);
    });
  });
}
