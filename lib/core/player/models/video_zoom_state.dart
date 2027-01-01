import 'package:flutter/foundation.dart' show immutable;
import 'package:flutter/painting.dart';

/// Picture zoom and pan for a video surface.
///
/// The state is expressed in surface pixels: [offset] moves the picture from
/// its centred position and [scale] grows it around the centre. A picture that
/// is not zoomed always has the identity state, so callers can treat "zoomed"
/// as a single check and never keep a stale offset at scale 1.
///
/// Responsibilities:
///
/// - hold the immutable zoom/pan value and clamp it to a usable range
/// - compute the next state for a pinch around a focal point and for a pan
///
/// It does not:
///
/// - know which player produced it or whether gestures are allowed right now
/// - apply itself to a widget tree (the surface does that)
@immutable
class VideoZoomState {
  const VideoZoomState({this.scale = 1.0, this.offset = Offset.zero});

  static const VideoZoomState identity = VideoZoomState();

  static const double minScale = 1.0;
  static const double maxScale = 4.0;

  final double scale;
  final Offset offset;

  bool get isZoomed => scale > minScale + 0.001 || offset != Offset.zero;

  double get clampedScale => scale.isFinite ? scale.clamp(minScale, maxScale).toDouble() : minScale;

  VideoZoomState copyWith({double? scale, Offset? offset}) {
    return VideoZoomState(scale: scale ?? this.scale, offset: offset ?? this.offset);
  }

  /// Pinches around [focalPoint], keeping the point under the fingers still.
  ///
  /// [focalPoint] is in surface pixels with the top-left corner as origin and
  /// [viewportSize] is the surface it was measured in; the picture scales about
  /// that surface's centre, so the focal point has to be taken relative to the
  /// same centre. Without a viewport the focal point is taken as already
  /// centre-relative.
  VideoZoomState scaleBy(double factor, Offset focalPoint, {Size? viewportSize}) {
    if (!factor.isFinite || factor <= 0) factor = 1.0;
    final previous = clampedScale;
    final target = (previous * factor).clamp(minScale, maxScale).toDouble();
    if (target <= minScale + 0.0001) return identity;
    if ((target - previous).abs() < 0.0001) return this;
    return _zoomedTo(target, previous, focalPoint, viewportSize);
  }

  /// Zooms to [nextScale] around [focalPoint] (surface pixels, top-left origin).
  VideoZoomState zoomTo(double nextScale, Offset focalPoint, {Size? viewportSize}) {
    final target = nextScale.isFinite ? nextScale.clamp(minScale, maxScale).toDouble() : minScale;
    if (target <= minScale + 0.0001) return identity;
    final previous = clampedScale;
    if ((target - previous).abs() < 0.0001) return this;
    return _zoomedTo(target, previous, focalPoint, viewportSize);
  }

  /// Solves `centre + target * (p - centre) + nextOffset = focalPoint` for the
  /// content point `p` that was under the fingers before the zoom, where
  /// `focalPoint = centre + previous * (p - centre) + offset`.
  ///
  /// `nextOffset = (focalPoint - centre) * (1 - ratio) + offset * ratio`.
  VideoZoomState _zoomedTo(double target, double previous, Offset focalPoint, Size? viewportSize) {
    final ratio = target / previous;
    final centre = viewportSize == null || viewportSize.isEmpty ? Offset.zero : viewportSize.center(Offset.zero);
    final nextOffset = (focalPoint - centre) * (1 - ratio) + offset * ratio;
    return VideoZoomState(scale: target, offset: _clampOffset(nextOffset, target, viewportSize));
  }

  /// Moves the zoomed picture by [delta], never past its own edge.
  VideoZoomState panBy(Offset delta, {Size? viewportSize}) {
    if (clampedScale <= minScale + 0.0001) return this;
    return VideoZoomState(scale: clampedScale, offset: _clampOffset(offset + delta, clampedScale, viewportSize));
  }

  VideoZoomState reset() => identity;

  /// Keeps the picture covering the surface: at [scale] the picture can travel
  /// at most `(scale - 1) / 2` of the surface in each direction before an edge
  /// would show.
  Offset _clampOffset(Offset raw, double scale, Size? viewport) {
    if (viewport == null || viewport.isEmpty) return raw;
    final maxX = (scale - 1) * viewport.width / 2;
    final maxY = (scale - 1) * viewport.height / 2;
    return Offset(raw.dx.clamp(-maxX, maxX).toDouble(), raw.dy.clamp(-maxY, maxY).toDouble());
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) || (other is VideoZoomState && other.scale == scale && other.offset == offset);
  }

  @override
  int get hashCode => Object.hash(scale, offset);

  @override
  String toString() => 'VideoZoomState(scale: $scale, offset: $offset)';
}
