import 'package:pure_live/core/index.dart';
import 'package:pure_live/domains/live/presentation/playback/widgets/video_player/video_controller.dart';

/// Applies the room's picture zoom to the raw video widget.
///
/// Only the picture is transformed; the picture cover and the controls sit
/// above it and keep their normal geometry. The picture is clipped to the
/// surface so a zoomed frame never paints over the room chrome.
///
/// Responsibilities:
///
/// - rebuild the picture transform when [VideoController.videoZoom] changes
/// - clip the zoomed picture to the surface
///
/// It does not:
///
/// - recognise gestures (the shared gesture layer does)
/// - decide when zoom is allowed (the controller does)
class VideoZoomSurface extends StatelessWidget {
  const VideoZoomSurface({super.key, required this.controller, required this.child});

  final VideoController controller;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final zoom = controller.videoZoom.value;
      // Built entry by entry instead of Matrix4.translate/scale: the matrix is
      // a pure scale about the centre plus a pixel translation, which is
      // exactly what the zoom state stores.
      //
      // The wrapper is always present, even at identity: swapping between the
      // bare child and a wrapped one would recreate the video widget (and its
      // native view) on the first pinch.
      final transform = Matrix4.identity()
        ..setEntry(0, 0, zoom.scale)
        ..setEntry(1, 1, zoom.scale)
        ..setEntry(0, 3, zoom.offset.dx)
        ..setEntry(1, 3, zoom.offset.dy);
      return ClipRect(
        child: Transform(alignment: Alignment.center, transform: transform, child: child),
      );
    });
  }
}
