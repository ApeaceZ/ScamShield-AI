import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'dart:convert';
import 'main.dart' show Api, C;
import 'background_recorder.dart';

class CallDetector {
  static const _channel = MethodChannel('scamshield/call_detection');
  static final CallDetector _instance = CallDetector._();
  CallDetector._();
  factory CallDetector() => _instance;

  bool _enabled = false;

  bool get enabled => _enabled;

  /// Initialize call detection (Android only)
  Future<void> init() async {
    // Platform check
    try {
      await _channel.invokeMethod('ping');
      _enabled = true;
    } catch (_) {
      _enabled = false;
    }
  }

  /// Open Accessibility Settings so user can enable our service
  Future<void> openAccessibilitySettings() async {
    try {
      await _channel.invokeMethod('openAccessibilitySettings');
    } catch (_) {
      // Fallback: open system settings
      await _channel.invokeMethod('openSettings');
    }
  }

  /// Set callbacks from native side
  Future<void> startListening({
    required Function(String number, String app) onCallDetected,
    required VoidCallback onCallEnded,
  }) async {
    if (!_enabled) return;

    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'onCallDetected':
          final args = call.arguments as Map<String, dynamic>;
          final number = args['number'] as String? ?? 'Unknown';
          final app = args['app'] as String? ?? 'Unknown';
          onCallDetected(number, app);
          break;
        case 'onCallEnded':
          onCallEnded();
          break;
      }
      return null;
    });

    await _channel.invokeMethod('startMonitoring');
  }

  Future<void> stopListening() async {
    try {
      await _channel.invokeMethod('stopMonitoring');
    } catch (_) {}
    _channel.setMethodCallHandler(null);
  }

  /// Check a detected number against the backend
  Future<Map<String, dynamic>> checkNumber(String number) async {
    try {
      final res = await http.post(
        Uri.parse(Api.checkNumber),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'phone_number': number}),
      );
      if (res.statusCode == 200) {
        return jsonDecode(res.body) as Map<String, dynamic>;
      }
    } catch (_) {}
    return {'status': 'UNKNOWN', 'category': 'Unknown'};
  }
}

/// Widget that shows a scam alert overlay when a call is detected
class CallAlertOverlay extends StatefulWidget {
  final Widget child;
  const CallAlertOverlay({super.key, required this.child});

  @override
  State<CallAlertOverlay> createState() => _CallAlertOverlayState();
}

class _CallAlertOverlayState extends State<CallAlertOverlay> {
  final _detector = CallDetector();
  final _recorder = BackgroundRecorder();
  bool _showAlert = false;
  String _callerNumber = '';
  String _callerApp = '';
  String _riskStatus = 'CHECKING';
  String _riskCategory = '';
  bool _loading = true;
  bool _isRecording = false;
  double _riskLevel = 0.0;
  String _riskLabel = '';
  Color _recordingRiskColor = Colors.grey;

  @override
  void initState() {
    super.initState();
    _recorder.onStatusChanged = () {
      if (mounted) setState(() => _isRecording = _recorder.isActive);
    };
    _recorder.onAnalysisResult = (transcript, risk, reason) {
      if (mounted) {
        setState(() {
          _riskLevel = risk;
          _riskLabel = risk > 0.7 ? 'High' : risk > 0.4 ? 'Medium' : 'Low';
          _recordingRiskColor = risk > 0.7 ? C.danger : risk > 0.4 ? C.suspicious : C.safe;
        });
      }
    };
    _initDetection();
  }

  Future<void> _initDetection() async {
    await _detector.init();
    if (!_detector.enabled) return;

    await _detector.startListening(
      onCallDetected: (number, app) async {
        setState(() {
          _showAlert = true;
          _callerNumber = number;
          _callerApp = app;
          _loading = true;
        });

        // Start background recording
        await _recorder.start(phoneNumber: number);

        // Check number against backend
        final result = await _detector.checkNumber(number);
        setState(() {
          _riskStatus = result['status'] as String? ?? 'UNKNOWN';
          _riskCategory = result['category'] as String? ?? 'Unknown';
          _loading = false;
        });
      },
      onCallEnded: () {
        _recorder.stop();
        if (mounted) {
          setState(() {
            _showAlert = false;
            _callerNumber = '';
            _callerApp = '';
            _riskStatus = 'CHECKING';
            _riskCategory = '';
            _isRecording = false;
            _riskLevel = 0.0;
            _riskLabel = '';
            _recordingRiskColor = Colors.grey;
          });
        }
      },
    );
  }

  @override
  void dispose() {
    _detector.stopListening();
    _recorder.dispose();
    super.dispose();
  }

  Color get _riskColor {
    switch (_riskStatus) {
      case 'SCAM':
        return C.danger;
      case 'SPAM':
        return C.suspicious;
      case 'SAFE':
        return C.safe;
      default:
        return C.caution;
    }
  }

  String get _riskIcon {
    switch (_riskStatus) {
      case 'SCAM':
        return '🚨';
      case 'SPAM':
        return '⚠️';
      case 'SAFE':
        return '✅';
      default:
        return '🔍';
    }
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        widget.child,
        if (_showAlert)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: Material(
              color: Colors.transparent,
              child: Container(
                padding: EdgeInsets.only(
                  top: MediaQuery.of(context).padding.top + 8,
                  left: 16,
                  right: 16,
                  bottom: 16,
                ),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [
                      _riskColor.withOpacity(0.95),
                      _riskColor.withOpacity(0.85),
                    ],
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          _riskIcon,
                          style: const TextStyle(fontSize: 28),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _loading
                                    ? 'Checking caller...'
                                    : _riskStatus == 'SCAM'
                                        ? 'SCAM CALL DETECTED'
                                        : _riskStatus == 'SPAM'
                                            ? 'SPAM CALL DETECTED'
                                            : _riskStatus == 'SAFE'
                                                ? 'Call appears safe'
                                                : 'Unknown caller',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 18,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                _callerApp.toUpperCase(),
                                style: TextStyle(
                                  color: Colors.white.withOpacity(0.8),
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (!_loading)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white.withOpacity(0.2),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(
                              _riskCategory,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.black.withOpacity(0.2),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.phone_in_talk_rounded,
                            color: Colors.white70,
                            size: 16,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _callerNumber,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 1.2,
                              ),
                            ),
                          ),
                           Text(
                             _riskStatus,
                             style: const TextStyle(
                               color: Colors.white,
                               fontSize: 13,
                               fontWeight: FontWeight.w800,
                             ),
                           ),
                        ],
                      ),
                    ),
                    if (!_loading && _riskStatus == 'SCAM') ...[
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          const Icon(
                            Icons.warning_amber_rounded,
                            color: Colors.white,
                            size: 16,
                          ),
                          const SizedBox(width: 6),
                          const Expanded(
                            child: Text(
                              'Do not share any personal information. '
                              'This caller has been reported as a scam.',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                                height: 1.3,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        RecordingOverlay(
          isRecording: _isRecording,
          riskLevel: _riskLevel,
          riskLabel: _riskLabel,
          riskColor: _recordingRiskColor,
        ),
      ],
    );
  }
}