/// Phase 4 — floating-bubble physics, pure Dart (no Flutter, no
/// platform channels) so it is unit-tested in test/phase4_test.dart.
///
/// The overlay window is shown with alignment `centerRight`, so the
/// native window position (`OverlayPosition.x`, as returned by
/// `FlutterOverlayWindow.getOverlayPosition()` and accepted by
/// `moveOverlay()`) is a *layout* x measured from the RIGHT edge:
/// layoutX = (screenWidth - bubbleSize) - screenX. All conversions
/// here assume that gravity; the native drag handler in the vendored
/// overlay plugin uses the same conversion
/// (OverlayService.layoutXToScreenX / screenXToLayoutX).
///
/// Behaviour:
/// - Drag anywhere (native drag, already enabled in showOverlay).
/// - On release the bubble settles at the nearest edge; a fast swipe
///   (fling) carries it with momentum first, then it settles.
/// - Once settled it HALF-HIDES: only [visibleSliver] dp stays on
///   screen. Tapping the sliver brings it back fully on-screen
///   (handled in overlay_main.dart).
enum BubbleEdge { left, right }

class BubblePhysics {
  /// Floating bubble size, Phase 4 (was 64 in Phase 3).
  static const double bubbleSize = 56;

  /// How much of the bubble stays visible when half-hidden.
  static const double visibleSliver = 16;

  /// Minimum release speed (dp/s) that counts as a fling/throw.
  static const double flingMinVelocity = 400;

  /// Constant deceleration applied to a fling (dp/s^2).
  static const double flingDeceleration = 2400;

  /// Which edge is nearer to a bubble whose centre is at [centreX].
  /// Ties go left (deterministic).
  static BubbleEdge nearestEdge(double centreX, double screenWidth) =>
      centreX <= screenWidth / 2 ? BubbleEdge.left : BubbleEdge.right;

  /// Screen x of the bubble's left edge when fully visible at [edge].
  static double edgeScreenX(BubbleEdge edge, double screenWidth) =>
      edge == BubbleEdge.left ? 0 : screenWidth - bubbleSize;

  /// Screen x of the bubble's left edge when half-hidden at [edge].
  /// Left: most of the bubble is off the left side, [visibleSliver]
  /// stays on-screen. Right: the bubble's right edge sits
  /// [visibleSliver] inside the screen.
  static double halfHiddenScreenX(BubbleEdge edge, double screenWidth) =>
      edge == BubbleEdge.left
          ? -(bubbleSize - visibleSliver)
          : screenWidth - visibleSliver;

  /// Convert a screen x (left edge, dp from the left screen edge) to
  /// the overlay layout x used by moveOverlay/getOverlayPosition.
  static double layoutXFromScreenX(double screenX, double screenWidth) =>
      (screenWidth - bubbleSize) - screenX;

  /// Inverse of [layoutXFromScreenX].
  static double screenXFromLayoutX(double layoutX, double screenWidth) =>
      (screenWidth - bubbleSize) - layoutX;

  /// Distance (dp, always >= 0) a fling with release speed
  /// [velocityDpPerSec] travels before stopping, under constant
  /// deceleration. Capped at [screenWidth] — a throw can never carry
  /// the bubble past the far edge.
  static double flingTravel(double velocityDpPerSec, double screenWidth) {
    final v = velocityDpPerSec.abs();
    final distance = (v * v) / (2 * flingDeceleration);
    return distance.clamp(0, screenWidth);
  }

  /// Where a released bubble settles, as a layout x: start from
  /// [screenX] (bubble left edge), glide with [velocityDpPerSec]
  /// momentum (signed: positive = rightward), then half-hide at the
  /// nearest edge of the glide's end position.
  static double settleLayoutX({
    required double screenX,
    required double velocityDpPerSec,
    required double screenWidth,
  }) {
    final travel = flingTravel(velocityDpPerSec, screenWidth);
    final direction = velocityDpPerSec >= 0 ? 1.0 : -1.0;
    final endLeft = (screenX + direction * travel).clamp(
      -(bubbleSize - visibleSliver),
      screenWidth - visibleSliver,
    );
    final edge = nearestEdge(endLeft + bubbleSize / 2, screenWidth);
    return layoutXFromScreenX(
      halfHiddenScreenX(edge, screenWidth),
      screenWidth,
    );
  }
}
