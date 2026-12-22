import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../theme/app_colors.dart';

/// How loud a recording is from its beginning to its end.
@immutable
class VoiceShape {
  final double seconds;

  /// Each from 0 to 1, the loudest being 1.
  final List<double> bars;
  const VoiceShape(this.seconds, this.bars);

  static const int _count = 48;

  /// Of a 16-bit WAV file, as our server sends them. Anything else has no length
  /// and level bars.
  factory VoiceShape.of(Uint8List? wav) {
    final flat = VoiceShape(0, List.filled(_count, 0.3));
    if (wav == null || wav.length < 44) return flat;
    final data = ByteData.sublistView(wav);
    String tag(int at) => String.fromCharCodes(wav, at, at + 4);
    if (tag(0) != 'RIFF' || tag(8) != 'WAVE') return flat;
    var rate = 0, channels = 1, bits = 0;
    for (var at = 12; at + 8 <= wav.length;) {
      final size = data.getUint32(at + 4, Endian.little), body = at + 8;
      if (tag(at) == 'fmt ' && body + 16 <= wav.length) {
        channels = data.getUint16(body + 2, Endian.little);
        rate = data.getUint32(body + 4, Endian.little);
        bits = data.getUint16(body + 14, Endian.little);
      } else if (tag(at) == 'data') {
        final samples = math.min(size, wav.length - body) ~/ 2;
        if (bits != 16 || rate == 0 || channels == 0 || samples < _count) return flat;
        final loud = [
          for (var i = 0; i < _count; i++)
            _loudness(data, body, samples * i ~/ _count, samples * (i + 1) ~/ _count),
        ];
        final most = loud.reduce(math.max);
        return VoiceShape(samples / channels / rate, [for (final v in loud) most == 0 ? 0 : v / most]);
      }
      at = body + size + (size & 1);
    }
    return flat;
  }

  static double _loudness(ByteData data, int body, int from, int to) {
    var sum = 0.0;
    for (var i = from; i < to; i++) {
      final v = data.getInt16(body + i * 2, Endian.little).toDouble();
      sum += v * v;
    }
    return math.sqrt(sum / (to - from));
  }
}

/// A recording as a row of bars that fill as it is heard: [done] from 0 to 1.
class VoiceWave extends StatelessWidget {
  final VoiceShape shape;
  final ValueListenable<double> done;
  final Color colour;
  final double height;
  const VoiceWave({super.key, required this.shape, required this.done, required this.colour, this.height = 44});

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: RepaintBoundary(
        child: CustomPaint(
          size: Size.fromHeight(height),
          painter: _WavePainter(shape, done, colour, AppColors.verseResting.withValues(alpha: 0.32)),
        ),
      ),
    );
  }
}

class _WavePainter extends CustomPainter {
  final VoiceShape shape;
  final ValueListenable<double> done;
  final Color colour, resting;
  _WavePainter(this.shape, this.done, this.colour, this.resting) : super(repaint: done);

  @override
  void paint(Canvas canvas, Size size) {
    final n = shape.bars.length, step = size.width / n, width = step * 0.56;
    final paint = Paint();
    for (final (i, loud) in shape.bars.indexed) {
      final tall = math.max(width, size.height * loud), left = step * i + (step - width) / 2;
      final bar = RRect.fromRectAndRadius(
          Rect.fromLTWH(left, (size.height - tall) / 2, width, tall), Radius.circular(width / 2));
      // The bar being heard fills from its left side.
      final filled = (done.value * n - i).clamp(0.0, 1.0);
      canvas.drawRRect(bar, paint..color = Color.lerp(resting, colour, filled)!);
    }
  }

  @override
  bool shouldRepaint(_WavePainter old) =>
      old.shape != shape || old.colour != colour || old.resting != resting || old.done != done;
}
