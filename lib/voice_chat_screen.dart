import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'audio_service.dart';
import 'gemini_live_service.dart';

class VoiceChatScreen extends StatefulWidget {
  const VoiceChatScreen({super.key});

  @override
  State<VoiceChatScreen> createState() => _VoiceChatScreenState();
}

class _VoiceChatScreenState extends State<VoiceChatScreen>
    with TickerProviderStateMixin {
  final _gemini = GeminiLiveService();
  final _audio = AudioService();
  final _apiKeyCtrl = TextEditingController();

  late AnimationController _pulseCtrl;
  late AnimationController _waveCtrl;

  GeminiConnectionState _connState = GeminiConnectionState.disconnected;
  bool _isMuted = false;
  bool _audioReady = false;
  String? _error;

  final List<StreamSubscription> _subs = [];

  @override
  void initState() {
    super.initState();

    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1500),
    );

    _waveCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3000),
    )..repeat();

    _loadApiKey();
    _initAudio();
  }

  Future<void> _loadApiKey() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString('gemini_api_key') ?? '';
    final envKey = dotenv.env['GEMINI_API_KEY'] ?? '';
    // Prefer saved key from previous session, fall back to .env
    _apiKeyCtrl.text =
        saved.isNotEmpty ? saved : (envKey != 'your_api_key_here' ? envKey : '');
  }

  Future<void> _saveApiKey(String key) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('gemini_api_key', key);
  }

  Future<void> _initAudio() async {
    _audioReady = await _audio.initialize();
    if (!_audioReady && mounted) {
      setState(() => _error = 'Microphone permission denied');
    }
  }

  Future<void> _connect() async {
    final key = _apiKeyCtrl.text.trim();
    if (key.isEmpty) {
      _showApiKeyDialog();
      return;
    }

    // Cancel any leftover subscriptions from a previous session
    for (final s in _subs) {
      s.cancel();
    }
    _subs.clear();

    setState(() {
      _error = null;
      _connState = GeminiConnectionState.connecting;
    });

    _subs.add(_gemini.stateStream.listen((s) {
      if (mounted) setState(() => _connState = s);
    }));

    _subs.add(_gemini.errorStream.listen((e) {
      if (mounted) setState(() => _error = e);
    }));

    _subs.add(_gemini.audioStream.listen((chunk) {
      _audio.playChunk(chunk);
    }));

    _subs.add(_gemini.interruptStream.listen((_) {
      _audio.clearAndStopPlayback();
    }));

    final ok = await _gemini.connect(apiKey: key);

    if (ok && mounted) {
      await _saveApiKey(key);
      await _audio.startRecording();
      _subs.add(_audio.pcmStream.listen((pcm) {
        if (!_isMuted) _gemini.sendAudio(pcm);
      }));
      _pulseCtrl.repeat(reverse: true);
    }
  }

  void _disconnect() {
    _pulseCtrl.stop();
    _pulseCtrl.reset();
    _audio.stopRecording();
    _audio.stopPlayback();
    _gemini.disconnect();
    for (final s in _subs) {
      s.cancel();
    }
    _subs.clear();
    setState(() {
      _connState = GeminiConnectionState.disconnected;
      _isMuted = false;
      _error = null;
    });
  }

  void _toggleMute() {
    setState(() => _isMuted = !_isMuted);
  }

  void _showApiKeyDialog() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1E1E2E),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text('Gemini API Key',
            style: TextStyle(color: Colors.white)),
        content: TextField(
          controller: _apiKeyCtrl,
          style: const TextStyle(color: Colors.white),
          decoration: InputDecoration(
            hintText: 'Paste your API key here',
            hintStyle: TextStyle(color: Colors.white.withOpacity(0.4)),
            filled: true,
            fillColor: Colors.white.withOpacity(0.08),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide.none,
            ),
          ),
          obscureText: true,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.pop(ctx);
              _connect();
            },
            child: const Text('Connect'),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    _waveCtrl.dispose();
    _apiKeyCtrl.dispose();
    for (final s in _subs) {
      s.cancel();
    }
    _gemini.dispose();
    _audio.dispose();
    super.dispose();
  }

  bool get _isActive => _connState == GeminiConnectionState.ready;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0F0F1A),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        centerTitle: true,
        title: const Text(
          'Gemini Voice Chat',
          style: TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w600,
            fontSize: 20,
          ),
        ),
        actions: [
          IconButton(
            icon: Icon(Icons.key_rounded,
                color: Colors.white.withOpacity(0.6)),
            onPressed: _showApiKeyDialog,
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            const SizedBox(height: 12),
            _buildStatusChip(),
            if (_error != null) ...[
              const SizedBox(height: 8),
              _buildErrorBanner(),
            ],
            const Spacer(),
            _buildOrb(),
            const SizedBox(height: 32),
            _buildStatusText(),
            const Spacer(),
            _buildControls(),
            const SizedBox(height: 40),
          ],
        ),
      ),
    );
  }

  Widget _buildStatusChip() {
    final (label, color) = switch (_connState) {
      GeminiConnectionState.disconnected => ('Disconnected', Colors.grey),
      GeminiConnectionState.connecting => ('Connecting...', Colors.amber),
      GeminiConnectionState.ready => ('Live', Colors.greenAccent),
      GeminiConnectionState.error => ('Error', Colors.redAccent),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      decoration: BoxDecoration(
        color: color.withOpacity(0.15),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withOpacity(0.4)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(shape: BoxShape.circle, color: color),
          ),
          const SizedBox(width: 8),
          Text(label,
              style: TextStyle(
                  color: color, fontSize: 13, fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }

  Widget _buildErrorBanner() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Colors.redAccent.withOpacity(0.1),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            const Icon(Icons.error_outline, color: Colors.redAccent, size: 18),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                _error!,
                style: const TextStyle(color: Colors.redAccent, fontSize: 12),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildOrb() {
    return SizedBox(
      width: 220,
      height: 220,
      child: AnimatedBuilder(
        animation: Listenable.merge([_pulseCtrl, _waveCtrl]),
        builder: (context, _) {
          final pulse =
              _isActive ? 1.0 + (_pulseCtrl.value * 0.15) : 1.0;

          return CustomPaint(
            painter: _OrbPainter(
              progress: _waveCtrl.value,
              isActive: _isActive,
              isMuted: _isMuted,
              pulse: pulse,
            ),
            size: const Size(220, 220),
          );
        },
      ),
    );
  }

  Widget _buildStatusText() {
    final text = switch (_connState) {
      GeminiConnectionState.disconnected => 'Tap Connect to start',
      GeminiConnectionState.connecting => 'Setting up...',
      GeminiConnectionState.ready =>
        _isMuted ? 'Muted — Gemini can\'t hear you' : 'Listening...',
      GeminiConnectionState.error => 'Something went wrong',
    };

    return Text(
      text,
      style: TextStyle(
        color: Colors.white.withOpacity(0.5),
        fontSize: 15,
      ),
    );
  }

  Widget _buildControls() {
    if (_connState == GeminiConnectionState.disconnected ||
        _connState == GeminiConnectionState.error) {
      return FilledButton.icon(
        onPressed: _connect,
        icon: const Icon(Icons.power_settings_new_rounded),
        label: const Text('Connect'),
        style: FilledButton.styleFrom(
          backgroundColor: const Color(0xFF4285F4),
          foregroundColor: Colors.white,
          padding: const EdgeInsets.symmetric(horizontal: 36, vertical: 16),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
          textStyle:
              const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
      );
    }

    if (_connState == GeminiConnectionState.connecting) {
      return const SizedBox(
        width: 48,
        height: 48,
        child: CircularProgressIndicator(
          color: Color(0xFF4285F4),
          strokeWidth: 3,
        ),
      );
    }

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        _CircleButton(
          icon: _isMuted ? Icons.mic_off_rounded : Icons.mic_rounded,
          color: _isMuted ? Colors.orange : Colors.white.withOpacity(0.15),
          iconColor: _isMuted ? Colors.white : Colors.white.withOpacity(0.8),
          size: 56,
          onTap: _toggleMute,
        ),
        const SizedBox(width: 24),
        _CircleButton(
          icon: Icons.call_end_rounded,
          color: Colors.redAccent,
          iconColor: Colors.white,
          size: 64,
          onTap: _disconnect,
        ),
      ],
    );
  }
}

class _CircleButton extends StatelessWidget {
  final IconData icon;
  final Color color;
  final Color iconColor;
  final double size;
  final VoidCallback onTap;

  const _CircleButton({
    required this.icon,
    required this.color,
    required this.iconColor,
    required this.size,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: color,
        ),
        child: Icon(icon, color: iconColor, size: size * 0.45),
      ),
    );
  }
}

class _OrbPainter extends CustomPainter {
  final double progress;
  final bool isActive;
  final bool isMuted;
  final double pulse;

  _OrbPainter({
    required this.progress,
    required this.isActive,
    required this.isMuted,
    required this.pulse,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final baseRadius = size.width / 2 * 0.55;

    if (isActive) {
      for (int i = 3; i > 0; i--) {
        final r = baseRadius + (i * 16.0 * pulse);
        final opacity = 0.04 * (4 - i);
        canvas.drawCircle(
          center,
          r,
          Paint()
            ..color = (isMuted ? Colors.orange : const Color(0xFF4285F4))
                .withOpacity(opacity),
        );
      }
    }

    if (isActive && !isMuted) {
      final wavePaint = Paint()
        ..color = const Color(0xFF4285F4).withOpacity(0.15)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2;

      for (int i = 0; i < 3; i++) {
        final waveProgress = (progress + i * 0.33) % 1.0;
        final waveRadius = baseRadius + (waveProgress * 40);
        final waveOpacity = (1.0 - waveProgress) * 0.3;
        wavePaint.color =
            const Color(0xFF4285F4).withOpacity(waveOpacity);
        canvas.drawCircle(center, waveRadius, wavePaint);
      }
    }

    final gradient = RadialGradient(
      colors: isActive
          ? (isMuted
              ? [Colors.orange.shade300, Colors.orange.shade700]
              : [const Color(0xFF6AB7FF), const Color(0xFF1A5BC4)])
          : [Colors.grey.shade400, Colors.grey.shade700],
    );

    final orbPaint = Paint()
      ..shader = gradient
          .createShader(Rect.fromCircle(center: center, radius: baseRadius));

    canvas.drawCircle(center, baseRadius * pulse, orbPaint);

    final highlight = Paint()
      ..shader = RadialGradient(
        center: const Alignment(-0.3, -0.3),
        colors: [Colors.white.withOpacity(0.3), Colors.transparent],
      ).createShader(
          Rect.fromCircle(center: center, radius: baseRadius * pulse));

    canvas.drawCircle(center, baseRadius * pulse, highlight);
  }

  @override
  bool shouldRepaint(covariant _OrbPainter old) => true;
}
