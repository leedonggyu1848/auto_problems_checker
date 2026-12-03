import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

/// A point in image space, normalized to 0..1 of width and height.
typedef Corner = ({double x, double y});

/// Paper corners in the order top-left, top-right, bottom-right, bottom-left.
typedef PaperCorners = List<Corner>;

/// Longest side, in pixels, of the image the heuristic detector works on.
const _detectSize = 480;

/// Square input size expected by the bundled DocAligner ONNX model.
const docAlignerInputSize = 256;

/// Longest side of a cropped page; larger crops are scaled down.
const maxCropSize = 2400;

/// Result of an optional ML paper detector: [usedModel] is false when the
/// runtime or model is unavailable (e.g. unit tests) so callers can fall back
/// to the heuristic detector; when true, [corners] is authoritative.
typedef PaperDetectionResult = ({bool usedModel, PaperCorners? corners});

/// Pluggable on-device ML detector wired at app startup.
Future<PaperDetectionResult> Function(Uint8List bytes)? paperDetector;

/// Finds the sheet of paper in a photo, entirely on the device. Uses the
/// bundled ML detector when available and falls back to the brightness
/// heuristic when the ML runtime cannot run (such as in unit tests).
Future<PaperCorners?> detectPaper(Uint8List bytes) async {
  final ml = paperDetector;
  if (ml != null) {
    final result = await ml(bytes);
    if (result.usedModel) return result.corners;
  }
  return compute(_detect, bytes);
}

/// Decodes [bytes] upright and converts it into a `[1, 3, 256, 256]` NCHW
/// float32 BGR tensor scaled to `0..1` for DocAligner.
Float32List prepareDocAlignerInput(Uint8List bytes) =>
    prepareDocAlignerInputImage(_decode(bytes));

/// Converts an already-decoded upright [source] image into a DocAligner input
/// tensor; exposed for tests.
Float32List prepareDocAlignerInputImage(img.Image source) {
  const size = docAlignerInputSize;
  const plane = size * size;
  final resized = img.copyResize(
    source,
    width: size,
    height: size,
    interpolation: img.Interpolation.linear,
  );
  final tensor = Float32List(3 * plane);
  var i = 0;
  for (var y = 0; y < size; y++) {
    for (var x = 0; x < size; x++) {
      final p = resized.getPixel(x, y);
      // DocAligner was trained on OpenCV BGR images scaled to [0, 1].
      tensor[i] = p.b / 255.0;
      tensor[plane + i] = p.g / 255.0;
      tensor[2 * plane + i] = p.r / 255.0;
      i++;
    }
  }
  return tensor;
}

/// Decodes a flattened `[1, 4, height, width]` DocAligner heatmap into
/// normalized `[TL, TR, BR, BL]` corners. Returns null if any corner fails the
/// confidence [threshold] or if the four points do not form a valid sheet.
PaperCorners? decodeDocAlignerHeatmap(
  List<num> heatmap,
  int height,
  int width, {
  double threshold = 0.3,
}) {
  final plane = height * width;
  if (height <= 0 || width <= 0 || heatmap.length < 4 * plane) return null;
  final pts = <math.Point<double>>[];
  final visited = Uint8List(plane);
  final queue = Int32List(plane);
  for (var c = 0; c < 4; c++) {
    final offset = c * plane;
    visited.fillRange(0, plane, 0);
    var bestCount = 0;
    var bestSumX = 0.0;
    var bestSumY = 0.0;
    for (var i = 0; i < plane; i++) {
      if (visited[i] != 0 || heatmap[offset + i] < threshold) continue;
      var head = 0, tail = 0;
      queue[tail++] = i;
      visited[i] = 1;
      var count = 0;
      var sumX = 0.0;
      var sumY = 0.0;
      while (head < tail) {
        final p = queue[head++];
        final x = p % width, y = p ~/ width;
        count++;
        sumX += x;
        sumY += y;
        if (x > 0 &&
            visited[p - 1] == 0 &&
            heatmap[offset + p - 1] >= threshold) {
          visited[p - 1] = 1;
          queue[tail++] = p - 1;
        }
        if (x + 1 < width &&
            visited[p + 1] == 0 &&
            heatmap[offset + p + 1] >= threshold) {
          visited[p + 1] = 1;
          queue[tail++] = p + 1;
        }
        if (y > 0 &&
            visited[p - width] == 0 &&
            heatmap[offset + p - width] >= threshold) {
          visited[p - width] = 1;
          queue[tail++] = p - width;
        }
        if (y + 1 < height &&
            visited[p + width] == 0 &&
            heatmap[offset + p + width] >= threshold) {
          visited[p + width] = 1;
          queue[tail++] = p + width;
        }
      }
      if (count > bestCount) {
        bestCount = count;
        bestSumX = sumX;
        bestSumY = sumY;
      }
    }
    if (bestCount == 0) return null;
    pts.add(
      math.Point(
        ((bestSumX / bestCount + 0.5) / width).clamp(0.0, 1.0),
        ((bestSumY / bestCount + 0.5) / height).clamp(0.0, 1.0),
      ),
    );
  }
  if (!_isConvexInOrder(pts) || _area(pts) < 0.05) return null;
  return [for (final p in pts) (x: p.x, y: p.y)];
}

/// Cuts the quadrilateral [corners] out of [bytes] and straightens it into
/// a rectangle with a perspective transform. Returns a JPEG.
Future<Uint8List> cropPaper(Uint8List bytes, PaperCorners corners) =>
    compute(_crop, (bytes, corners));

img.Image _decode(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) {
    throw const FormatException('지원하지 않는 사진입니다. JPEG 또는 PNG를 선택하세요.');
  }
  return img.bakeOrientation(decoded);
}

PaperCorners? _detect(Uint8List bytes) => detectPaperIn(_decode(bytes));

/// Detection on a decoded, upright image; exposed for tests.
PaperCorners? detectPaperIn(img.Image source) {
  final scale = _detectSize / math.max(source.width, source.height);
  final small = scale < 1
      ? img.copyResize(
          source,
          width: (source.width * scale).round(),
          height: (source.height * scale).round(),
          interpolation: img.Interpolation.average,
        )
      : source;
  final w = small.width, h = small.height;
  final gray = Uint8List(w * h);
  for (final p in small) {
    gray[p.y * w + p.x] = (0.299 * p.r + 0.587 * p.g + 0.114 * p.b)
        .round()
        .clamp(0, 255);
  }
  final blurred = _boxBlur(_boxBlur(gray, w, h), w, h);
  final threshold = _otsu(blurred);
  final mask = Uint8List(w * h);
  for (var i = 0; i < mask.length; i++) {
    mask[i] = blurred[i] > threshold ? 1 : 0;
  }
  final component = _largestComponent(mask, w, h);
  if (component == null || component.length < w * h * 0.15) return null;

  // The outline is enough for the hull: leftmost and rightmost per row.
  final left = List<int>.filled(h, w), right = List<int>.filled(h, -1);
  for (final i in component) {
    final x = i % w, y = i ~/ w;
    if (x < left[y]) left[y] = x;
    if (x > right[y]) right[y] = x;
  }
  final outline = <math.Point<double>>[
    for (var y = 0; y < h; y++)
      if (right[y] >= 0) ...[
        math.Point(left[y].toDouble(), y.toDouble()),
        math.Point(right[y].toDouble() + 1, y.toDouble()),
        math.Point(left[y].toDouble(), y + 1.0),
        math.Point(right[y].toDouble() + 1, y + 1.0),
      ],
  ];
  final hull = _convexHull(outline);
  if (hull.length < 4) return null;
  final quad = _bestQuad(hull);
  final quadArea = _area(quad), hullArea = _area(hull);
  // A sheet's outline is close to its quadrilateral; blobs are not.
  if (quadArea < w * h * 0.15 || quadArea < hullArea * 0.9) return null;
  return [for (final p in quad) (x: p.x / w, y: p.y / h)];
}

Uint8List _crop((Uint8List, PaperCorners) job) {
  final (bytes, corners) = job;
  final rgb = _decode(bytes).convert(numChannels: 3, format: img.Format.uint8);
  final out = warpPaper(rgb, corners);
  return Uint8List.fromList(img.encodeJpg(out, quality: 92));
}

/// Straightens [corners] of [src] into a rectangle; exposed for tests.
img.Image warpPaper(img.Image src, PaperCorners corners) {
  final pts = [
    for (final c in corners)
      math.Point(c.x * (src.width - 1), c.y * (src.height - 1)),
  ];
  double dist(math.Point<double> a, math.Point<double> b) => a.distanceTo(b);
  var width = math.max(dist(pts[0], pts[1]), dist(pts[3], pts[2]));
  var height = math.max(dist(pts[0], pts[3]), dist(pts[1], pts[2]));
  final shrink = maxCropSize / math.max(width, height);
  if (shrink < 1) {
    width *= shrink;
    height *= shrink;
  }
  final ow = math.max(2, width.round()), oh = math.max(2, height.round());
  final h = _homography([
    const math.Point(0.0, 0.0),
    math.Point(ow - 1.0, 0.0),
    math.Point(ow - 1.0, oh - 1.0),
    math.Point(0.0, oh - 1.0),
  ], pts);
  final out = img.Image(width: ow, height: oh);
  final data = src.toUint8List(), sw = src.width, sh = src.height;
  final dst = out.toUint8List();
  for (var y = 0; y < oh; y++) {
    for (var x = 0; x < ow; x++) {
      final d = h[6] * x + h[7] * y + 1;
      final sx = ((h[0] * x + h[1] * y + h[2]) / d).clamp(0.0, sw - 1.0);
      final sy = ((h[3] * x + h[4] * y + h[5]) / d).clamp(0.0, sh - 1.0);
      final x0 = sx.floor(), y0 = sy.floor();
      final x1 = math.min(x0 + 1, sw - 1), y1 = math.min(y0 + 1, sh - 1);
      final fx = sx - x0, fy = sy - y0;
      final o = (y * ow + x) * 3;
      for (var c = 0; c < 3; c++) {
        final a = data[(y0 * sw + x0) * 3 + c],
            b = data[(y0 * sw + x1) * 3 + c];
        final e = data[(y1 * sw + x0) * 3 + c],
            f = data[(y1 * sw + x1) * 3 + c];
        dst[o + c] =
            ((a * (1 - fx) + b * fx) * (1 - fy) + (e * (1 - fx) + f * fx) * fy)
                .round();
      }
    }
  }
  return out;
}

Uint8List _boxBlur(Uint8List src, int w, int h) {
  final out = Uint8List(src.length);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      var sum = 0, n = 0;
      for (var dy = -2; dy <= 2; dy++) {
        final yy = y + dy;
        if (yy < 0 || yy >= h) continue;
        for (var dx = -2; dx <= 2; dx++) {
          final xx = x + dx;
          if (xx < 0 || xx >= w) continue;
          sum += src[yy * w + xx];
          n++;
        }
      }
      out[y * w + x] = sum ~/ n;
    }
  }
  return out;
}

/// Threshold that best separates dark and bright pixels.
int _otsu(Uint8List gray) {
  final hist = List<int>.filled(256, 0);
  for (final v in gray) {
    hist[v]++;
  }
  final total = gray.length;
  var sumAll = 0.0;
  for (var i = 0; i < 256; i++) {
    sumAll += i * hist[i];
  }
  var sumBack = 0.0, weightBack = 0, best = 0.0, threshold = 127;
  for (var t = 0; t < 256; t++) {
    weightBack += hist[t];
    if (weightBack == 0) continue;
    final weightFore = total - weightBack;
    if (weightFore == 0) break;
    sumBack += t * hist[t];
    final meanBack = sumBack / weightBack;
    final meanFore = (sumAll - sumBack) / weightFore;
    final between =
        weightBack * weightFore * (meanBack - meanFore) * (meanBack - meanFore);
    if (between > best) {
      best = between;
      threshold = t;
    }
  }
  return threshold;
}

List<int>? _largestComponent(Uint8List mask, int w, int h) {
  final seen = Uint8List(mask.length);
  List<int>? best;
  final stack = <int>[];
  for (var start = 0; start < mask.length; start++) {
    if (mask[start] == 0 || seen[start] == 1) continue;
    final pixels = <int>[];
    stack.add(start);
    seen[start] = 1;
    while (stack.isNotEmpty) {
      final i = stack.removeLast();
      pixels.add(i);
      final x = i % w, y = i ~/ w;
      for (final n in [
        if (x > 0) i - 1,
        if (x < w - 1) i + 1,
        if (y > 0) i - w,
        if (y < h - 1) i + w,
      ]) {
        if (mask[n] == 1 && seen[n] == 0) {
          seen[n] = 1;
          stack.add(n);
        }
      }
    }
    if (best == null || pixels.length > best.length) best = pixels;
  }
  return best;
}

double _cross(
  math.Point<double> o,
  math.Point<double> a,
  math.Point<double> b,
) => (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x);

/// Convex hull, clockwise in image coordinates (y down).
List<math.Point<double>> _convexHull(List<math.Point<double>> points) {
  final pts = points.toSet().toList()
    ..sort((a, b) => a.x != b.x ? a.x.compareTo(b.x) : a.y.compareTo(b.y));
  if (pts.length < 3) return pts;
  final lower = <math.Point<double>>[], upper = <math.Point<double>>[];
  for (final p in pts) {
    while (lower.length >= 2 &&
        _cross(lower[lower.length - 2], lower.last, p) <= 0) {
      lower.removeLast();
    }
    lower.add(p);
  }
  for (final p in pts.reversed) {
    while (upper.length >= 2 &&
        _cross(upper[upper.length - 2], upper.last, p) <= 0) {
      upper.removeLast();
    }
    upper.add(p);
  }
  return [...lower..removeLast(), ...upper..removeLast()];
}

double _area(List<math.Point<double>> poly) {
  var sum = 0.0;
  for (var i = 0; i < poly.length; i++) {
    final a = poly[i], b = poly[(i + 1) % poly.length];
    sum += a.x * b.y - b.x * a.y;
  }
  return sum.abs() / 2;
}

/// Four hull points enclosing the most area, ordered TL, TR, BR, BL.
List<math.Point<double>> _bestQuad(List<math.Point<double>> hull) {
  int pick(double Function(math.Point<double>) score) {
    var best = 0;
    for (var i = 1; i < hull.length; i++) {
      if (score(hull[i]) > score(hull[best])) best = i;
    }
    return best;
  }

  // Start from the extreme points, then let each corner slide along the
  // hull while that grows the area.
  final idx = [
    pick((p) => -(p.x + p.y)),
    pick((p) => p.x - p.y),
    pick((p) => p.x + p.y),
    pick((p) => p.y - p.x),
  ];
  var improved = true;
  for (var round = 0; improved && round < 20; round++) {
    improved = false;
    for (var k = 0; k < 4; k++) {
      var best = _area([for (final i in idx) hull[i]]);
      for (var c = 0; c < hull.length; c++) {
        final trial = [...idx]..[k] = c;
        if (trial.toSet().length < 4) continue;
        final quad = [for (final i in trial) hull[i]];
        final area = _area(quad);
        if (area > best + 1e-6 && _isConvexInOrder(quad)) {
          best = area;
          idx[k] = c;
          improved = true;
        }
      }
    }
  }
  return [for (final i in idx) hull[i]];
}

bool _isConvexInOrder(List<math.Point<double>> q) {
  for (var i = 0; i < 4; i++) {
    if (_cross(q[i], q[(i + 1) % 4], q[(i + 2) % 4]) <= 0) return false;
  }
  return true;
}

/// Homography mapping each of [from] onto the matching point of [to], as
/// the 8 free entries of a 3x3 matrix with h33 = 1.
List<double> _homography(
  List<math.Point<double>> from,
  List<math.Point<double>> to,
) {
  final a = List.generate(8, (_) => List<double>.filled(9, 0));
  for (var i = 0; i < 4; i++) {
    final (x, y) = (from[i].x, from[i].y);
    final (u, v) = (to[i].x, to[i].y);
    a[2 * i] = [x, y, 1, 0, 0, 0, -u * x, -u * y, u];
    a[2 * i + 1] = [0, 0, 0, x, y, 1, -v * x, -v * y, v];
  }
  for (var col = 0; col < 8; col++) {
    var pivot = col;
    for (var r = col + 1; r < 8; r++) {
      if (a[r][col].abs() > a[pivot][col].abs()) pivot = r;
    }
    final tmp = a[col];
    a[col] = a[pivot];
    a[pivot] = tmp;
    final p = a[col][col];
    if (p.abs() < 1e-12) throw const FormatException('네 점이 한 줄에 놓여 자를 수 없습니다.');
    for (var c = col; c < 9; c++) {
      a[col][c] /= p;
    }
    for (var r = 0; r < 8; r++) {
      if (r == col) continue;
      final f = a[r][col];
      if (f == 0) continue;
      for (var c = col; c < 9; c++) {
        a[r][c] -= f * a[col][c];
      }
    }
  }
  return [for (var r = 0; r < 8; r++) a[r][8]];
}

/// Corners inset from the image edges, for placing points by hand.
const PaperCorners defaultCorners = [
  (x: 0.1, y: 0.1),
  (x: 0.9, y: 0.1),
  (x: 0.9, y: 0.9),
  (x: 0.1, y: 0.9),
];
