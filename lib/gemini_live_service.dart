import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:web_socket_channel/io.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

enum GeminiConnectionState {
  disconnected,
  connecting,
  ready,
  error,
}

class GeminiLiveService {
  static const String _wsUrl =
      'wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent';

  WebSocketChannel? _channel;
  Completer<bool>? _setupCompleter;

  final _audioController = StreamController<Uint8List>.broadcast();
  final _stateController = StreamController<GeminiConnectionState>.broadcast();
  final _errorController = StreamController<String>.broadcast();
  final _interruptController = StreamController<void>.broadcast();

  Stream<Uint8List> get audioStream => _audioController.stream;
  Stream<GeminiConnectionState> get stateStream => _stateController.stream;
  Stream<String> get errorStream => _errorController.stream;
  Stream<void> get interruptStream => _interruptController.stream;

  GeminiConnectionState _state = GeminiConnectionState.disconnected;
  GeminiConnectionState get state => _state;

  void _setState(GeminiConnectionState s) {
    _state = s;
    _stateController.add(s);
  }

  Future<bool> connect({
    required String apiKey,
    String model = 'models/gemini-2.5-flash-native-audio-preview-12-2025',
    String voice = 'Puck',
    String systemPrompt =
        'You are a helpful and friendly AI assistant. Keep responses concise.',
  }) async {
    if (_state == GeminiConnectionState.connecting) return false;
    if (_state == GeminiConnectionState.ready) return true;

    _setState(GeminiConnectionState.connecting);

    try {
      final uri = Uri.parse('$_wsUrl?key=$apiKey');
      _channel = IOWebSocketChannel.connect(uri);
      await _channel!.ready;

      _setupCompleter = Completer<bool>();

      _channel!.stream.listen(
        _onMessage,
        onError: (error) {
          _errorController.add(error.toString());
          _setState(GeminiConnectionState.error);
          _completeSetup(false);
        },
        onDone: () {
          final code = _channel?.closeCode;
          final reason = _channel?.closeReason;
          final detail = [
            if (code != null) 'code=$code',
            if (reason != null && reason.isNotEmpty) reason,
          ].join(' ');

          if (_setupCompleter != null && !_setupCompleter!.isCompleted) {
            _errorController
                .add('Server closed connection${detail.isNotEmpty ? ': $detail' : ''}');
            _setState(GeminiConnectionState.error);
            _completeSetup(false);
          } else if (_state != GeminiConnectionState.disconnected) {
            _setState(GeminiConnectionState.disconnected);
          }
        },
      );

      final setup = jsonEncode({
        'setup': {
          'model': model,
          'generationConfig': {
            'responseModalities': ['AUDIO'],
            'speechConfig': {
              'voiceConfig': {
                'prebuiltVoiceConfig': {'voiceName': voice}
              }
            }
          },
          'systemInstruction': {
            'parts': [
              {'text': systemPrompt}
            ]
          },
        }
      });

      _channel!.sink.add(setup);

      return await _setupCompleter!.future.timeout(
        const Duration(seconds: 15),
        onTimeout: () {
          _errorController.add('Setup timed out — no response from server');
          _setState(GeminiConnectionState.error);
          return false;
        },
      );
    } catch (e) {
      _errorController.add('Connection failed: $e');
      _setState(GeminiConnectionState.error);
      _completeSetup(false);
      return false;
    }
  }

  void _completeSetup(bool value) {
    if (_setupCompleter != null && !_setupCompleter!.isCompleted) {
      _setupCompleter!.complete(value);
    }
  }

  void _onMessage(dynamic raw) {
    try {
      if (raw is! String) return;
      final data = jsonDecode(raw) as Map<String, dynamic>;

      if (data.containsKey('setupComplete')) {
        _setState(GeminiConnectionState.ready);
        _completeSetup(true);
        return;
      }

      if (data.containsKey('error')) {
        final err = data['error'];
        final msg = err is Map ? (err['message'] ?? err.toString()) : err.toString();
        _errorController.add('API error: $msg');
        return;
      }

      final sc = data['serverContent'] as Map<String, dynamic>?;
      if (sc == null) return;

      if (sc['interrupted'] == true) {
        _interruptController.add(null);
        return;
      }

      final mt = sc['modelTurn'] as Map<String, dynamic>?;
      if (mt != null) {
        final parts = mt['parts'] as List<dynamic>?;
        if (parts != null) {
          for (final part in parts) {
            final inline = (part as Map<String, dynamic>)['inlineData']
                as Map<String, dynamic>?;
            if (inline != null && inline['data'] != null) {
              final bytes = base64Decode(inline['data'] as String);
              _audioController.add(Uint8List.fromList(bytes));
            }
          }
        }
      }
    } catch (e) {
      _errorController.add('Parse error: $e');
    }
  }

  void sendAudio(Uint8List pcm) {
    if (_state != GeminiConnectionState.ready || _channel == null) return;

    _channel!.sink.add(jsonEncode({
      'realtimeInput': {
        'audio': {
          'mimeType': 'audio/pcm',
          'data': base64Encode(pcm),
        }
      }
    }));
  }

  void disconnect() {
    _channel?.sink.close();
    _channel = null;
    _setState(GeminiConnectionState.disconnected);
  }

  void dispose() {
    disconnect();
    _audioController.close();
    _stateController.close();
    _errorController.close();
    _interruptController.close();
  }
}
