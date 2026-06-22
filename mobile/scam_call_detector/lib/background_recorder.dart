import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'auth_service.dart';
import 'main.dart' show Api, C;

/// Auto-records speakerphone audio when a call is detected
/// and sends chunks to backend for scam analysis
class BackgroundRecorder {
  static final BackgroundRecorder _instance = BackgroundRecorder._();
  BackgroundRecorder._();
  factory BackgroundRecorder() => _instance;

  final _recorder = AudioRecorder();
  Timer? _timer;
  bool _isActive = false;
  bool _isProcessing = false;
  String _sessionId = '';
  String _phoneNumber = 'unknown';

  // Callbacks for UI updates
  VoidCallback? onStatusChanged;
  void Function(String transcript, double risk, String reason)? onAnalysisResult;

  bool get isActive => _isActive;

  Future<void> start({
    required String phoneNumber,
    String? sessionId,
  }) async {
    if (_isActive) return;

    _phoneNumber = phoneNumber;
    _sessionId = sessionId ?? DateTime.now().millisecondsSinceEpoch.toString();
    _isActive = true;

    // First recording immediately
    await _recordChunk();

    // Then every 7 seconds
    _timer = Timer.periodic(const Duration(seconds: 7), (_) async {
      if (_isActive && !_isProcessing) {
        await _recordChunk();
      }
    });
  }

  Future<void> stop() async {
    _isActive = false;
    _timer?.cancel();
    try {
      if (await _recorder.isRecording()) {
        await _recorder.stop();
      }
    } catch (_) {}
  }

  Future<void> _recordChunk() async {
    if (_isProcessing) return;
    _isProcessing = true;

    try {
      // Ensure we have permission
      if (!await _recorder.hasPermission()) {
        _isProcessing = false;
        return;
      }

      final dir = await getTemporaryDirectory();
      final path = '${dir.path}/bg_scan_${DateTime.now().millisecondsSinceEpoch}.wav';

      await _recorder.start(
        const RecordConfig(
          encoder: AudioEncoder.wav,
          sampleRate: 16000,
          numChannels: 1,
          bitRate: 256000,
        ),
        path: path,
      );

      // Record for 5 seconds
      await Future.delayed(const Duration(seconds: 5));
      final recordedPath = await _recorder.stop();

      if (recordedPath != null) {
        await _sendForAnalysis(recordedPath);
      }
    } catch (e) {
      debugPrint('Background recorder error: $e');
    } finally {
      _isProcessing = false;
    }
  }

  Future<void> _sendForAnalysis(String path) async {
    try {
      final file = File(path);
      if (!await file.exists()) return;

      // Skip if too short (silence)
      if (await file.length() < 5000) return;

      final req = http.MultipartRequest('POST', Uri.parse(Api.analyze));
      req.fields['phone_number'] = _phoneNumber;
      req.fields['session_id'] = _sessionId;

      final auth = AuthService();
      if (auth.isLoggedIn) {
        req.headers.addAll(auth.authHeaders);
      }

      req.files.add(await http.MultipartFile.fromPath('file', path));

      final res = await req.send().timeout(const Duration(seconds: 45));
      final body = await res.stream.bytesToString();

      if (res.statusCode == 200) {
        final data = jsonDecode(body) as Map<String, dynamic>;
        final transcript = (data['recognized_text'] ?? '').toString();
        final probability = (data['scam_probability'] as num?)?.toDouble() ?? 0.0;
        final reason = (data['reason'] ?? '').toString();

        debugPrint('Background analysis: ${(probability * 100).round()}% - $reason');

        onAnalysisResult?.call(transcript, probability, reason);
      }
    } catch (e) {
      debugPrint('Background send error: $e');
    }
  }

  void dispose() {
    stop();
    _recorder.dispose();
  }
}

/// Floating overlay widget for background recording status
class RecordingOverlay extends StatelessWidget {
  final bool isRecording;
  final double riskLevel;
  final String riskLabel;
  final VoidCallback? onTap;
  final Color riskColor;

  const RecordingOverlay({
    super.key,
    required this.isRecording,
    required this.riskLevel,
    required this.riskLabel,
    this.onTap,
    required this.riskColor,
  });

  @override
  Widget build(BuildContext context) {
    if (!isRecording) return const SizedBox.shrink();

    return Positioned(
      bottom: 100,
      right: 16,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: C.card.withOpacity(0.95),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: riskColor.withOpacity(0.5)),
            boxShadow: [
              BoxShadow(
                color: riskColor.withOpacity(0.3),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  color: C.danger,
                  borderRadius: BorderRadius.circular(5),
                ),
                child: AnimatedOpacity(
                  opacity: 1.0,
                  duration: const Duration(milliseconds: 500),
                  child: Container(
                    decoration: BoxDecoration(
                      color: C.danger,
                      borderRadius: BorderRadius.circular(5),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              const Text(
                'REC',
                style: TextStyle(
                  color: C.danger,
                  fontWeight: FontWeight.w900,
                  fontSize: 11,
                ),
              ),
              if (riskLevel > 0) ...[
                const SizedBox(width: 8),
                Container(
                  width: 1,
                  height: 14,
                  color: Colors.white24,
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: riskColor.withOpacity(0.2),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    '${(riskLevel * 100).round()}% $riskLabel',
                    style: TextStyle(
                      color: riskColor,
                      fontWeight: FontWeight.w800,
                      fontSize: 10,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}