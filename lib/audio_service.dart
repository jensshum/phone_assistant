import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_sound/flutter_sound.dart';
import 'package:permission_handler/permission_handler.dart';

class AudioService {
  final FlutterSoundRecorder _recorder = FlutterSoundRecorder();
  final FlutterSoundPlayer _player = FlutterSoundPlayer();

  StreamController<Uint8List>? _recorderSink;
  final _pcmOutput = StreamController<Uint8List>.broadcast();

  Stream<Uint8List> get pcmStream => _pcmOutput.stream;

  bool _recorderOpen = false;
  bool _playerOpen = false;
  bool _isRecording = false;
  bool _isPlaying = false;

  bool get isRecording => _isRecording;

  Future<bool> initialize() async {
    final status = await Permission.microphone.request();
    if (!status.isGranted) return false;

    await _recorder.openRecorder();
    _recorderOpen = true;

    await _player.openPlayer();
    _playerOpen = true;

    return true;
  }

  Future<void> startRecording() async {
    if (_isRecording || !_recorderOpen) return;

    _recorderSink = StreamController<Uint8List>();
    _recorderSink!.stream.listen((data) {
      _pcmOutput.add(data);
    });

    await _recorder.startRecorder(
      toStream: _recorderSink!.sink,
      codec: Codec.pcm16,
      sampleRate: 16000,
      numChannels: 1,
    );
    _isRecording = true;
  }

  Future<void> stopRecording() async {
    if (!_isRecording) return;
    await _recorder.stopRecorder();
    _recorderSink?.close();
    _recorderSink = null;
    _isRecording = false;
  }

  Future<void> playChunk(Uint8List pcm) async {
    if (!_playerOpen) return;

    if (!_isPlaying) {
      await _player.startPlayerFromStream(
        codec: Codec.pcm16,
        sampleRate: 24000,
        numChannels: 1,
        bufferSize: 8192,
        interleaved: true,
      );
      _isPlaying = true;
    }

    _player.uint8ListSink?.add(pcm);
  }

  Future<void> stopPlayback() async {
    if (!_isPlaying) return;
    try {
      await _player.stopPlayer();
    } catch (_) {}
    _isPlaying = false;
  }

  Future<void> clearAndStopPlayback() async {
    await stopPlayback();
  }

  Future<void> dispose() async {
    await stopRecording();
    await stopPlayback();
    if (_recorderOpen) await _recorder.closeRecorder();
    if (_playerOpen) await _player.closePlayer();
    _pcmOutput.close();
  }
}
