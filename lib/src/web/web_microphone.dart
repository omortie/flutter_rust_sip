/// The browser's microphone, shared by all calls like the native capture device.
library;

import 'dart:js_interop';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:web/web.dart' as web;

class WebMicrophone {
  web.MediaStream? _capture;
  web.AudioContext? _context;
  web.GainNode? _gain;
  web.AnalyserNode? _analyser;
  Future<web.MediaStream>? _opening;

  /// Gain given to the next capture, or the current one: 0 mutes, 1 is unity.
  double _level = 1;
  int _users = 0;

  double get gain => _level;

  /// Opens the microphone, which asks the person for permission the first
  /// time, and returns the stream to send. Every call to this must be matched
  /// by [release].
  Future<web.MediaStream> acquire() async {
    _users++;
    try {
      return await (_opening ??= _open());
    } catch (_) {
      _users--;
      _opening = null;
      rethrow;
    }
  }

  Future<web.MediaStream> _open() async {
    final capture = await web.window.navigator.mediaDevices
        .getUserMedia(web.MediaStreamConstraints(audio: true.toJS))
        .toDart;
    final context = web.AudioContext();
    final gain = context.createGain()..gain.value = _level;
    final analyser = context.createAnalyser()..fftSize = 1024;
    final destination = context.createMediaStreamDestination();
    context.createMediaStreamSource(capture)
      ..connect(gain)
      ..connect(analyser);
    gain.connect(destination);
    // Level is read before gain, like the native input meter.
    await context.resume().toDart;
    _capture = capture;
    _context = context;
    _gain = gain;
    _analyser = analyser;
    return destination.stream;
  }

  /// Ends one use. The microphone closes with the last one.
  void release() {
    if (_users > 0) _users--;
    if (_users == 0) _close();
  }

  void _close() {
    _capture?.getTracks().toDart.forEach((track) => track.stop());
    _context?.close();
    _capture = _context = _gain = _analyser = _opening = null;
  }

  /// Sets the capture gain, which the caller has checked is between 0 and 4.
  void setGain(double value) {
    _level = value;
    _gain?.gain.value = value;
  }

  /// Input level from 0 to 1, or 0 while no call uses the microphone.
  double get inputLevel {
    final analyser = _analyser;
    if (analyser == null) return 0;
    final samples = Uint8List(analyser.fftSize);
    analyser.getByteTimeDomainData(samples.toJS);
    var sum = 0.0;
    for (final sample in samples) {
      final value = (sample - 128) / 128;
      sum += value * value;
    }
    return math.min(1, math.sqrt(sum / samples.length));
  }
}
