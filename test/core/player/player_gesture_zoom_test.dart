import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pure_live/core/player/models/video_zoom_state.dart';
import 'package:pure_live/core/player/presentation/player_ui_controller.dart';

class _FakeUiController implements PlayerUiController {
  int brightnessCalls = 0;
  int volumeCalls = 0;
  double brightness = 0.5;
  double volume = 0.5;

  @override
  bool get uiSupportsBrightnessGesture => true;

  @override
  Future<double?> uiBrightness() async => brightness;

  @override
  Future<void> uiSetBrightness(double value) async {
    brightness = value;
    brightnessCalls++;
  }

  @override
  Future<double?> uiVolume() async => volume;

  @override
  Future<void> uiSetVolume(double value) async {
    volume = value;
    volumeCalls++;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeZoomHost implements PlayerZoomHost {
  _FakeZoomHost({this.enabled = true});

  bool enabled;
  VideoZoomState state = VideoZoomState.identity;

  @override
  bool get zoomGesturesEnabled => enabled;

  @override
  VideoZoomState get zoomState => state;

  @override
  void setZoomState(VideoZoomState value) => state = value;
}

Widget _surface({required _FakeUiController ui, required _FakeZoomHost zoom, bool enabled = true}) {
  return MaterialApp(
    home: Scaffold(
      body: Center(
        child: SizedBox(
          width: 400,
          height: 300,
          child: PlayerGestureLayer(controller: ui, enabled: enabled, zoom: zoom),
        ),
      ),
    ),
  );
}

void main() {
  group('播放手势层的画面缩放', () {
    testWidgets('双指张开把画面放大', (tester) async {
      final ui = _FakeUiController();
      final zoom = _FakeZoomHost();
      await tester.pumpWidget(_surface(ui: ui, zoom: zoom));

      final centre = tester.getCenter(find.byType(PlayerGestureLayer));
      final first = await tester.startGesture(centre - const Offset(50, 0));
      final second = await tester.startGesture(centre + const Offset(50, 0));
      await first.moveBy(const Offset(-50, 0));
      await second.moveBy(const Offset(50, 0));
      await tester.pump();

      expect(zoom.state.scale, greaterThan(1.2));
      expect(zoom.state.scale, lessThanOrEqualTo(VideoZoomState.maxScale));
      expect(ui.brightnessCalls, 0);
      expect(ui.volumeCalls, 0);

      await first.up();
      await second.up();
      await tester.pump();
    });

    testWidgets('双指捏合把画面缩回原始大小', (tester) async {
      final ui = _FakeUiController();
      final zoom = _FakeZoomHost()..state = const VideoZoomState(scale: 2.0, offset: Offset(40, -20));
      await tester.pumpWidget(_surface(ui: ui, zoom: zoom));

      final centre = tester.getCenter(find.byType(PlayerGestureLayer));
      final first = await tester.startGesture(centre - const Offset(100, 0));
      final second = await tester.startGesture(centre + const Offset(100, 0));
      await first.moveBy(const Offset(50, 0));
      await second.moveBy(const Offset(-50, 0));
      await tester.pump();

      expect(zoom.state.scale, lessThan(1.5));
      expect(zoom.state.scale, greaterThanOrEqualTo(VideoZoomState.minScale));

      await first.up();
      await second.up();
      await tester.pump();
    });

    testWidgets('放大后单指拖动平移画面，不再改动亮度或音量', (tester) async {
      final ui = _FakeUiController();
      final zoom = _FakeZoomHost()..state = const VideoZoomState(scale: 2.0);
      await tester.pumpWidget(_surface(ui: ui, zoom: zoom));

      final start = tester.getCenter(find.byType(PlayerGestureLayer)) - const Offset(120, 0);
      final gesture = await tester.startGesture(start);
      await gesture.moveBy(const Offset(0, -60));
      await tester.pump();

      // The picture follows the finger: dragging up moves the picture up, so
      // the offset from the centre becomes negative on the dy axis.
      expect(zoom.state.offset.dy, closeTo(-60.0, 0.001));
      expect(zoom.state.scale, closeTo(2.0, 1e-9));
      expect(ui.brightnessCalls, 0);
      expect(ui.volumeCalls, 0);

      await gesture.up();
      await tester.pump();
    });

    testWidgets('未放大时左侧上下拖动仍然调整亮度', (tester) async {
      final ui = _FakeUiController();
      final zoom = _FakeZoomHost();
      await tester.pumpWidget(_surface(ui: ui, zoom: zoom));

      final start = tester.getCenter(find.byType(PlayerGestureLayer)) - const Offset(120, 0);
      final gesture = await tester.startGesture(start);
      await gesture.moveBy(const Offset(0, -80));
      await tester.pump();

      expect(ui.brightnessCalls, greaterThan(0));
      expect(ui.brightness, greaterThan(0.5));
      expect(zoom.state, VideoZoomState.identity);

      await gesture.up();
      await tester.pump();
    });

    testWidgets('未放大时右侧上下拖动仍然调整音量', (tester) async {
      final ui = _FakeUiController();
      final zoom = _FakeZoomHost();
      await tester.pumpWidget(_surface(ui: ui, zoom: zoom));

      final start = tester.getCenter(find.byType(PlayerGestureLayer)) + const Offset(120, 0);
      final gesture = await tester.startGesture(start);
      await gesture.moveBy(const Offset(0, 80));
      await tester.pump();

      expect(ui.volumeCalls, greaterThan(0));
      expect(ui.volume, lessThan(0.5));
      expect(zoom.state, VideoZoomState.identity);

      await gesture.up();
      await tester.pump();
    });

    testWidgets('当前不允许缩放时，双指不会改变画面', (tester) async {
      final ui = _FakeUiController();
      final zoom = _FakeZoomHost(enabled: false);
      await tester.pumpWidget(_surface(ui: ui, zoom: zoom));

      final centre = tester.getCenter(find.byType(PlayerGestureLayer));
      final first = await tester.startGesture(centre - const Offset(50, 0));
      final second = await tester.startGesture(centre + const Offset(50, 0));
      await first.moveBy(const Offset(-50, 0));
      await second.moveBy(const Offset(50, 0));
      await tester.pump();

      expect(zoom.state, VideoZoomState.identity);
      await first.up();
      await second.up();
      await tester.pump();
    });

    testWidgets('手势层整体禁用时（竖屏全屏恢复手势场景）拖动与缩放都不生效', (tester) async {
      final ui = _FakeUiController();
      final zoom = _FakeZoomHost();
      await tester.pumpWidget(_surface(ui: ui, zoom: zoom, enabled: false));

      final centre = tester.getCenter(find.byType(PlayerGestureLayer));
      final first = await tester.startGesture(centre - const Offset(50, 0));
      final second = await tester.startGesture(centre + const Offset(50, 0));
      await first.moveBy(const Offset(-50, 0));
      await second.moveBy(const Offset(50, 0));
      await tester.pump();
      expect(zoom.state, VideoZoomState.identity);

      await first.up();
      await second.up();
      await tester.pump();

      final single = await tester.startGesture(centre - const Offset(120, 0));
      await single.moveBy(const Offset(0, -80));
      await tester.pump();
      expect(ui.brightnessCalls, 0);
      expect(ui.volumeCalls, 0);
      expect(zoom.state, VideoZoomState.identity);

      await single.up();
      await tester.pump();
    });
  });
}
