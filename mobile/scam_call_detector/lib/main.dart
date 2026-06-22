import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'auth_service.dart';
import 'auth_pages.dart';
import 'call_detector.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Initialize auth service (load token from storage)
  final authService = AuthService();
  await authService.init();

  runApp(ScamShieldApp(authService: authService));
}

class ScamShieldApp extends StatefulWidget {
  final AuthService authService;
  const ScamShieldApp({super.key, required this.authService});

  @override
  State<ScamShieldApp> createState() => _ScamShieldAppState();
}

class _ScamShieldAppState extends State<ScamShieldApp> {
  bool _isLoggedIn = false;

  @override
  void initState() {
    super.initState();
    _isLoggedIn = widget.authService.isLoggedIn;
  }

  void _onLoggedIn() {
    setState(() => _isLoggedIn = true);
  }

  void _onLogout() async {
    await widget.authService.logout();
    setState(() => _isLoggedIn = false);
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'ScamShield AI',
      themeMode: ThemeMode.dark,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        scaffoldBackgroundColor: C.bg,
        colorScheme: ColorScheme.fromSeed(seedColor: C.purple, brightness: Brightness.dark),
        navigationBarTheme: NavigationBarThemeData(
          backgroundColor: C.card,
          indicatorColor: C.purple.withOpacity(.2),
        ),
      ),
      home: _isLoggedIn
          ? CallAlertOverlay(child: MainShell(onLogout: _onLogout))
          : LoginPage(onLoggedIn: _onLoggedIn),
    );
  }
}

class C {
  static const bg = Color(0xFF07080D);
  static const card = Color(0xFF11131B);
  static const border = Color(0x22FFFFFF);
  static const safe = Color(0xFF3DDC97);
  static const caution = Color(0xFFFFC857);
  static const suspicious = Color(0xFFFF9F43);
  static const danger = Color(0xFFFF4D6D);
  static const blue = Color(0xFF6EA8FE);
  static const purple = Color(0xFF8B5CF6);
}

class Api {
  static const base = 'https://kilogram-surfboard-senate.ngrok-free.dev';
  static const analyze = '$base/analyze';
  static const checkNumber = '$base/check-number';
  static const reportNumber = '$base/report-number';
  static const startSession = '$base/start-session';
  static const endSession = '$base/end-session';
  static const heatmap = '$base/heatmap';
}

enum RiskLevel { unknown, safe, caution, suspicious, high }

extension RiskX on RiskLevel {
  String get label => switch (this) {
        RiskLevel.high => 'Scam Alert',
        RiskLevel.suspicious => 'Suspicious',
        RiskLevel.caution => 'Caution',
        RiskLevel.safe => 'Protected',
        RiskLevel.unknown => 'Standby',
      };

  Color get color => switch (this) {
        RiskLevel.high => C.danger,
        RiskLevel.suspicious => C.suspicious,
        RiskLevel.caution => C.caution,
        RiskLevel.safe => C.safe,
        RiskLevel.unknown => C.blue,
      };

  IconData get icon => switch (this) {
        RiskLevel.high => Icons.warning_amber_rounded,
        RiskLevel.suspicious => Icons.error_outline_rounded,
        RiskLevel.caution => Icons.visibility_outlined,
        RiskLevel.safe => Icons.verified_user_rounded,
        RiskLevel.unknown => Icons.shield_outlined,
      };
}

class CallLogItem {
  final String number;
  final String status;
  final String transcript;
  final DateTime time;
  CallLogItem({required this.number, required this.status, required this.transcript, required this.time});
}

class ReportedNumber {
  final String number;
  final String status;
  final DateTime time;
  ReportedNumber({required this.number, required this.status, required this.time});
}

class RiskPoint {
  final int index;
  final double score;
  final RiskLevel risk;
  RiskPoint(this.index, this.score, this.risk);
}

class ScamResult {
  final bool speechDetected;
  final String transcript;
  final int chunkScore;
  final int totalScore;
  final RiskLevel sessionRisk;
  final RiskLevel chunkRisk;
  final List<String> hits;
  final double probability;
  final String reason;
  final List<String> recommendations;
  final String finalDecision;
  final String numberStatus;
  final String numberCategory;
  final int reportCount;
  final double reputationScore;
  final Map<String, double> breakdown;
  final bool askUserToBlock;

  ScamResult({
    required this.speechDetected,
    required this.transcript,
    required this.chunkScore,
    required this.totalScore,
    required this.sessionRisk,
    required this.chunkRisk,
    required this.hits,
    required this.probability,
    required this.reason,
    required this.recommendations,
    required this.finalDecision,
    required this.numberStatus,
    required this.numberCategory,
    required this.reportCount,
    required this.reputationScore,
    required this.breakdown,
    required this.askUserToBlock,
  });
}

class MainShell extends StatefulWidget {
  final VoidCallback onLogout;
  const MainShell({super.key, required this.onLogout});

  @override
  State<MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<MainShell> {
  int index = 0;
  final logs = <CallLogItem>[];
  final reports = <ReportedNumber>[];

  @override
  Widget build(BuildContext context) {
    final pages = [
      ProtectPage(
        onLogAdded: (x) => setState(() => logs.insert(0, x)),
        onReportAdded: (x) => setState(() => reports.insert(0, x)),
        onLogout: widget.onLogout,
      ),
      LogsPage(logs: logs),
      ReportsPage(reports: reports),
      const AnalyticsPage(),
    ];
    return Scaffold(
      body: IndexedStack(index: index, children: pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: index,
        onDestinationSelected: (i) => setState(() => index = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.shield_outlined), selectedIcon: Icon(Icons.shield), label: 'Protect'),
          NavigationDestination(icon: Icon(Icons.history), label: 'Logs'),
          NavigationDestination(icon: Icon(Icons.flag_outlined), selectedIcon: Icon(Icons.flag), label: 'Reports'),
          NavigationDestination(icon: Icon(Icons.analytics_outlined), selectedIcon: Icon(Icons.analytics), label: 'Stats'),
        ],
      ),
    );
  }
}

class ProtectPage extends StatefulWidget {
  final void Function(CallLogItem item) onLogAdded;
  final void Function(ReportedNumber item) onReportAdded;
  final VoidCallback? onLogout;
  const ProtectPage({super.key, required this.onLogAdded, required this.onReportAdded, this.onLogout});

  @override
  State<ProtectPage> createState() => _ProtectPageState();
}

class _ProtectPageState extends State<ProtectPage> {
  final recorder = AudioRecorder();
  Timer? timer;

  bool active = false;
  bool processing = false;
  bool saved = false;
  bool blockPromptShown = false;
  bool voiceMonitoring = true;
  bool vibrationAlert = true;
bool showAdvanced = false;

RTCPeerConnection? peerConnection;
MediaStream? localStream;

bool webrtcConnected = false;
String webrtcStatus = 'Disconnected';

Future<void> initWebRTC() async {

  try {

    setState(() {
      webrtcStatus = 'Initializing WebRTC...';
      status = 'Preparing audio stream';
      reason = 'Creating RTCPeerConnection';
    });

    final config = {
      'iceServers': [
        {
          'urls': [
            'stun:stun.l.google.com:19302',
          ]
        }
      ]
    };

    peerConnection = await createPeerConnection(config);

    localStream = await navigator.mediaDevices.getUserMedia({
      'audio': {
        'echoCancellation': true,
        'noiseSuppression': true,
        'autoGainControl': true,
      },
      'video': false,
    });

    for (var track in localStream!.getTracks()) {
      peerConnection!.addTrack(track, localStream!);
    }

    peerConnection!.onConnectionState = (state) {

      if (!mounted) return;

      setState(() {
        webrtcStatus = 'Connection State: ${state.toString()}';
      });

    };

    peerConnection!.onIceConnectionState = (state) {

      if (!mounted) return;

      setState(() {
        webrtcStatus = 'ICE State: ${state.toString()}';
      });

    };

    peerConnection!.onTrack = (event) {

      if (!mounted) return;

      setState(() {
        webrtcStatus = 'Audio Track Connected';
      });

    };

    final offer = await peerConnection!.createOffer();

    await peerConnection!.setLocalDescription(offer);

    setState(() {
      webrtcConnected = true;
      webrtcStatus = 'WebRTC microphone stream active';
      status = 'WebRTC active';
      reason = 'Microphone connected to WebRTC';
    });

  } catch (e) {

    setState(() {
      webrtcConnected = false;
      webrtcStatus = 'WebRTC failed: $e';
      status = 'WebRTC initialization failed';
      reason = e.toString();
    });

  }
}

Future<void> stopWebRTC() async {

  try {

    if (localStream != null) {

      for (var track in localStream!.getTracks()) {
        track.stop();
      }

      await localStream!.dispose();
    }

    await peerConnection?.close();

    localStream = null;
    peerConnection = null;

    setState(() {
      webrtcConnected = false;
      webrtcStatus = 'Disconnected';
      status = 'WebRTC stopped';
      reason = 'Audio stream closed';
    });

  } catch (e) {

    setState(() {
      webrtcStatus = 'Failed stopping WebRTC: $e';
    });

  }
}

String sessionId = '';
  String phoneNumber = '';
  String numberStatus = 'UNKNOWN';
  String numberCategory = 'Unknown';
  int reportCount = 0;
  double reputationScore = 0;

  RiskLevel risk = RiskLevel.unknown;
  RiskLevel lastChunkRisk = RiskLevel.unknown;
  double probability = .08;
  int chunkScore = 0;
  int sessionScore = 0;
  String status = 'Protection idle';
  String transcript = 'Start protection to monitor the call.';
  String reason = 'No analysis yet.';
  String finalDecision = 'No active call';
  List<String> recommendations = [];
  List<String> signals = [];
  Map<String, double> breakdown = {'keyword': 0, 'pattern': 0, 'urgency': 0, 'overall': .08};
  final points = <RiskPoint>[];
  int chartIndex = 0;
  int safeCount = 0;
  int suspiciousCount = 0;
  int highCount = 0;

  @override
  void dispose() {
    timer?.cancel();
    recorder.dispose();
    super.dispose();
  }

  Future<void> startProtection() async {
    if (!voiceMonitoring) {
      setState(() {
        risk = RiskLevel.caution;
        status = 'Voice monitoring disabled';
        reason = 'Enable Voice Monitoring first.';
      });
      return;
    }
    if (!await recorder.hasPermission()) {
      setState(() {
        risk = RiskLevel.caution;
        status = 'Microphone permission denied';
        reason = 'Microphone permission is required.';
      });
      return;
    }

    final number = _generateNumber();
    await checkNumber(number);
    await startBackendSession(number);

    setState(() {
      active = true;
      processing = false;
      saved = false;
      blockPromptShown = false;
      risk = RiskLevel.unknown;
      lastChunkRisk = RiskLevel.unknown;
      probability = .08;
      chunkScore = 0;
      sessionScore = 0;
      transcript = 'Listening...';
      reason = 'Waiting for clear speech.';
      status = 'Live call protection active';
      finalDecision = 'Live monitoring';
      recommendations = [];
      signals = [];
      breakdown = {'keyword': 0, 'pattern': 0, 'urgency': 0, 'overall': .08};
      points.clear();
      chartIndex = 0;
    });

    await recordChunkAndAnalyze();
    timer?.cancel();
    timer = Timer.periodic(const Duration(seconds: 7), (_) async {
      if (active && !processing) await recordChunkAndAnalyze();
    });
  }

  Future<void> stopProtection() async {
    active = false;
    timer?.cancel();
    try {
      if (await recorder.isRecording()) await recorder.stop();
    } catch (_) {}
    await endBackendSession();
    if (!saved && phoneNumber.isNotEmpty) {
      saved = true;
      widget.onLogAdded(CallLogItem(number: phoneNumber, status: risk.label, transcript: transcript, time: DateTime.now()));
    }
    setState(() {
      status = 'Monitoring stopped';
      finalDecision = 'Session saved';
    });
  }

  Future<void> startBackendSession(String number) async {
    try {
      final res = await http.post(Uri.parse(Api.startSession), headers: {'Content-Type': 'application/json'}, body: jsonEncode({'phone_number': number}));
      if (res.statusCode == 200) sessionId = (jsonDecode(res.body)['session_id'] ?? '').toString();
    } catch (_) {
      sessionId = DateTime.now().millisecondsSinceEpoch.toString();
    }
  }

  Future<void> endBackendSession() async {
    if (sessionId.isEmpty) return;
    try {
      await http.post(Uri.parse(Api.endSession), headers: {'Content-Type': 'application/json'}, body: jsonEncode({'session_id': sessionId}));
    } catch (_) {}
  }

  Future<void> checkNumber(String number) async {
    try {
      final res = await http.post(Uri.parse(Api.checkNumber), headers: {'Content-Type': 'application/json'}, body: jsonEncode({'phone_number': number}));
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      setState(() {
        phoneNumber = number;
        numberStatus = (data['status'] ?? 'UNKNOWN').toString();
        numberCategory = (data['category'] ?? 'Unknown').toString();
        reportCount = _int(data['report_count']);
        reputationScore = _double(data['reputation_score']);
      });
    } catch (_) {
      setState(() {
        phoneNumber = number;
        numberStatus = 'UNKNOWN';
        numberCategory = 'Backend not connected';
      });
    }
  }

  Future<void> reportCurrentNumber() async {
    if (phoneNumber.isEmpty) return;
    try {
      final res = await http.post(Uri.parse(Api.reportNumber), headers: {'Content-Type': 'application/json'}, body: jsonEncode({'phone_number': phoneNumber, 'category': 'SCAM'}));
      if (res.statusCode == 200) {
        final data = (jsonDecode(res.body)['data'] as Map?) ?? {};
        await checkNumber(phoneNumber);
        widget.onReportAdded(ReportedNumber(number: phoneNumber, status: (data['status'] ?? numberStatus).toString(), time: DateTime.now()));
        if (mounted) _snack('Number reported successfully');
      }
    } catch (e) {
      if (mounted) _snack('Report failed: $e');
    }
  }

  Future<void> recordChunkAndAnalyze() async {
    if (processing) return;
    processing = true;
    try {
      final dir = await getTemporaryDirectory();
      final path = '${dir.path}/scamshield_${DateTime.now().millisecondsSinceEpoch}.wav';
      setState(() => status = 'Listening...');
      await recorder.start(const RecordConfig(encoder: AudioEncoder.wav, sampleRate: 16000, numChannels: 1, bitRate: 256000), path: path);
      await Future.delayed(const Duration(seconds: 5));
      final recordedPath = await recorder.stop();
      if (recordedPath != null) await sendToBackend(recordedPath);
    } catch (e) {
      setState(() {
        risk = maxRisk(risk, RiskLevel.caution);
        status = 'Recording error';
        reason = e.toString();
      });
    } finally {
      processing = false;
    }
  }

  Future<void> sendToBackend(String path) async {
    try {
      final file = File(path);
      if (!await file.exists()) return;
      if (await file.length() < 5000) {
        setState(() {
          status = 'Waiting for speech';
          reason = 'Silence detected. Previous risk is kept.';
        });
        return;
      }
      setState(() => status = 'Analyzing call...');
      final req = http.MultipartRequest('POST', Uri.parse(Api.analyze));
      req.fields['phone_number'] = phoneNumber;
      req.fields['session_id'] = sessionId.isEmpty ? 'default' : sessionId;

      // Add auth token if available
      final auth = AuthService();
      if (auth.isLoggedIn) {
        req.headers.addAll(auth.authHeaders);
      }

      req.files.add(await http.MultipartFile.fromPath('file', path));
      final res = await req.send().timeout(const Duration(seconds: 45));
      final body = await res.stream.bytesToString();
      if (res.statusCode != 200) {
        setState(() {
          risk = maxRisk(risk, RiskLevel.caution);
          status = 'Backend error';
          reason = body;
        });
        return;
      }
      applyResult(mapResult(jsonDecode(body) as Map<String, dynamic>));
    } catch (e) {
      setState(() {
        risk = maxRisk(risk, RiskLevel.caution);
        status = 'Connection error';
        reason = e.toString();
      });
    }
  }

  ScamResult mapResult(Map<String, dynamic> data) {
    final raw = (data['ai_breakdown'] as Map?) ?? {};
    return ScamResult(
      speechDetected: data['speech_detected'] == true,
      transcript: (data['recognized_text'] ?? '').toString(),
      chunkScore: _int(data['chunk_score']),
      totalScore: _int(data['total_score']),
      sessionRisk: riskFromText((data['session_risk'] ?? data['risk_level'] ?? 'LOW').toString()),
      chunkRisk: riskFromText((data['chunk_risk'] ?? 'LOW').toString()),
      hits: ((data['hits'] as List?) ?? []).map((e) => e.toString()).toList(),
      probability: _double(data['scam_probability']).clamp(.01, .99),
      reason: (data['reason'] ?? 'No explanation available.').toString(),
      recommendations: ((data['recommendations'] as List?) ?? []).map((e) => e.toString()).toList(),
      finalDecision: (data['final_decision'] ?? '').toString(),
      numberStatus: (data['number_status'] ?? numberStatus).toString(),
      numberCategory: (data['number_category'] ?? numberCategory).toString(),
      reportCount: _int(data['report_count']),
      reputationScore: _double(data['reputation_score']),
      breakdown: {
        'keyword': _double(raw['keyword']),
        'pattern': _double(raw['pattern']),
        'urgency': _double(raw['urgency']),
        'overall': _double(raw['overall']).clamp(0, 1),
      },
      askUserToBlock: data['ask_user_to_block'] == true,
    );
  }

  void applyResult(ScamResult result) {
    if (!result.speechDetected && result.transcript.trim().isEmpty) {
      setState(() {
        status = 'No speech detected';
        reason = result.reason;
      });
      return;
    }
    setState(() {
      risk = result.sessionRisk;
      lastChunkRisk = result.chunkRisk;
      probability = result.probability;
      chunkScore = result.chunkScore;
      sessionScore = result.totalScore;
      status = result.sessionRisk == RiskLevel.high ? 'High risk detected' : 'Monitoring active';
      reason = result.reason;
      finalDecision = result.finalDecision.isEmpty ? result.sessionRisk.label : result.finalDecision;
      recommendations = result.recommendations;
      numberStatus = result.numberStatus;
      numberCategory = result.numberCategory;
      reportCount = result.reportCount;
      reputationScore = result.reputationScore;
      breakdown = result.breakdown;
      signals = <String>{...signals, ...result.hits}.where((e) => e.trim().isNotEmpty).toList();
      if (result.transcript.trim().isNotEmpty && !transcript.contains(result.transcript)) {
        transcript = transcript == 'Listening...' ? result.transcript : '$transcript\n${result.transcript}';
      }
      points.add(RiskPoint(chartIndex++, probability, risk));
      if (result.chunkRisk == RiskLevel.high) highCount++;
      if (result.chunkRisk == RiskLevel.suspicious) suspiciousCount++;
      if (result.chunkRisk == RiskLevel.safe) safeCount++;
    });
    if (result.sessionRisk == RiskLevel.high && vibrationAlert) HapticFeedback.heavyImpact();
    if (result.askUserToBlock && !blockPromptShown) {
      blockPromptShown = true;
      showBlockPrompt();
    }
  }

  void showBlockPrompt() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => Container(
        padding: const EdgeInsets.fromLTRB(22, 18, 22, 28),
        decoration: const BoxDecoration(color: C.card, borderRadius: BorderRadius.vertical(top: Radius.circular(32))),
        child: SafeArea(
          top: false,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(width: 42, height: 5, decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(99))),
            const SizedBox(height: 24),
            const Icon(Icons.block_rounded, color: C.danger, size: 58),
            const SizedBox(height: 14),
            const Text('Block this caller?', style: TextStyle(fontSize: 27, fontWeight: FontWeight.w900)),
            const SizedBox(height: 10),
            Text(phoneNumber.isEmpty ? 'This call contains high-risk scam signals.' : '$phoneNumber contains high-risk scam signals.', textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70, height: 1.5)),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: () async {
                Navigator.pop(context);
                await reportCurrentNumber();
                if (mounted) _snack('Reported. Real Android blocking requires native CallScreeningService.');
              },
              icon: const Icon(Icons.block),
              label: const Text('Block / Report Caller'),
              style: FilledButton.styleFrom(backgroundColor: C.danger, foregroundColor: Colors.white, minimumSize: const Size(double.infinity, 54), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18))),
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close_rounded), label: const Text('Not Now'), style: OutlinedButton.styleFrom(minimumSize: const Size(double.infinity, 54), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)))),
          ]),
        ),
      ),
    );
  }

  String _generateNumber() {
    final numbers = ['+60123456789', '+60111111111', '+60187654321', '+60199999999', '+60187654399'];
    numbers.shuffle();
    return numbers.first;
  }

  RiskLevel riskFromText(String text) {
    final v = text.toUpperCase();
    if (v == 'HIGH') return RiskLevel.high;
    if (v == 'SUSPICIOUS') return RiskLevel.suspicious;
    if (v == 'CAUTION') return RiskLevel.caution;
    if (v == 'LOW') return RiskLevel.safe;
    return RiskLevel.unknown;
  }

  RiskLevel maxRisk(RiskLevel a, RiskLevel b) {
    const rank = {RiskLevel.unknown: 0, RiskLevel.safe: 1, RiskLevel.caution: 2, RiskLevel.suspicious: 3, RiskLevel.high: 4};
    return rank[b]! > rank[a]! ? b : a;
  }

  int _int(dynamic v) => v is int ? v : v is num ? v.round() : int.tryParse(v?.toString() ?? '') ?? 0;
  double _double(dynamic v) => v is num ? v.toDouble() : double.tryParse(v?.toString() ?? '') ?? 0;
  void _snack(String msg) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg), behavior: SnackBarBehavior.floating));

  @override
  Widget build(BuildContext context) {
    final accent = risk.color;
    return Scaffold(
      body: Container(
        decoration: BoxDecoration(gradient: RadialGradient(center: Alignment.topCenter, radius: 1.15, colors: [accent.withOpacity(.22), C.bg, C.bg])),
        child: SafeArea(
          child: ListView(padding: const EdgeInsets.fromLTRB(20, 14, 20, 24), children: [
            Header(active: active, onLogout: widget.onLogout),
            const SizedBox(height: 22),
            HeroCard(risk: risk, lastChunkRisk: lastChunkRisk, probability: probability, status: status, finalDecision: finalDecision, phoneNumber: phoneNumber, numberStatus: numberStatus, numberCategory: numberCategory, reportCount: reportCount),
            const SizedBox(height: 16),
            Controls(
  active: active,
  onStart: startProtection,
  onStop: stopProtection,
  onReport: phoneNumber.isEmpty ? null : reportCurrentNumber,
  webrtcConnected: webrtcConnected,
  initWebRTC: initWebRTC,
  stopWebRTC: stopWebRTC,
  webrtcStatus: webrtcStatus,
),
            const SizedBox(height: 16),
            Row(children: [Expanded(child: MiniStat('Safe', safeCount, Icons.verified_outlined, C.safe)), const SizedBox(width: 10), Expanded(child: MiniStat('Watch', suspiciousCount, Icons.visibility_outlined, C.suspicious)), const SizedBox(width: 10), Expanded(child: MiniStat('Scam', highCount, Icons.block_outlined, C.danger))]),
            const SizedBox(height: 16),
            LiveSummary(transcript: transcript, reason: reason, recommendations: recommendations, signals: signals, chunkScore: chunkScore, sessionScore: sessionScore, risk: risk),
            const SizedBox(height: 12),
            InkWell(onTap: () => setState(() => showAdvanced = !showAdvanced), borderRadius: BorderRadius.circular(18), child: Container(padding: const EdgeInsets.all(16), decoration: BoxDecoration(color: C.card, borderRadius: BorderRadius.circular(18), border: Border.all(color: C.border)), child: Row(children: [const Icon(Icons.tune_rounded), const SizedBox(width: 10), const Expanded(child: Text('Advanced Details', style: TextStyle(fontWeight: FontWeight.w800))), Icon(showAdvanced ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down)]))),
            if (showAdvanced) ...[
              const SizedBox(height: 12),
              ChartCard(points: points, color: accent),
              const SizedBox(height: 12),
              BreakdownCard(values: breakdown, color: accent),
              const SizedBox(height: 12),
              AppCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Protection Settings', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
                SwitchListTile(value: voiceMonitoring, onChanged: (v) => setState(() => voiceMonitoring = v), title: const Text('Voice Monitoring'), subtitle: const Text('Analyze spoken call audio')),
                SwitchListTile(value: vibrationAlert, onChanged: (v) => setState(() => vibrationAlert = v), title: const Text('Vibration Alert'), subtitle: const Text('Haptic warning on high risk')),
              ])),
            ]
          ]),
        ),
      ),
    );
  }
}

class Header extends StatelessWidget {
  final bool active;
  final VoidCallback? onLogout;
  const Header({super.key, required this.active, this.onLogout});
  @override
  Widget build(BuildContext context) => Row(children: [
        Container(width: 48, height: 48, decoration: BoxDecoration(borderRadius: BorderRadius.circular(18), gradient: const LinearGradient(colors: [C.purple, Color(0xFF4F46E5)])), child: const Icon(Icons.shield_rounded, color: Colors.white)),
        const SizedBox(width: 14),
        const Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text('ScamShield AI', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w900)), SizedBox(height: 3), Text('Real-time voice scam protection', style: TextStyle(color: Colors.white60))])),
        Container(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8), decoration: BoxDecoration(color: active ? C.safe.withOpacity(.14) : Colors.white.withOpacity(.06), borderRadius: BorderRadius.circular(999), border: Border.all(color: active ? C.safe.withOpacity(.4) : C.border)), child: Text(active ? 'LIVE' : 'IDLE', style: TextStyle(fontWeight: FontWeight.w800, color: active ? C.safe : Colors.white70))),
        if (onLogout != null) ...[
          const SizedBox(width: 8),
          IconButton(
            icon: const Icon(Icons.logout_rounded, color: Colors.white54, size: 20),
            onPressed: onLogout,
            tooltip: 'Logout',
          ),
        ]
      ]);
}

class HeroCard extends StatelessWidget {
  final RiskLevel risk, lastChunkRisk;
  final double probability;
  final String status, finalDecision, phoneNumber, numberStatus, numberCategory;
  final int reportCount;
  const HeroCard({super.key, required this.risk, required this.lastChunkRisk, required this.probability, required this.status, required this.finalDecision, required this.phoneNumber, required this.numberStatus, required this.numberCategory, required this.reportCount});
  @override
  Widget build(BuildContext context) {
    final color = risk.color;
    return AppCard(child: Column(children: [
      Row(children: [CircleAvatar(radius: 31, backgroundColor: color.withOpacity(.15), child: Icon(risk.icon, color: color, size: 34)), const SizedBox(width: 16), Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(risk.label, style: TextStyle(fontSize: 30, fontWeight: FontWeight.w900, color: color)), Text(status, style: const TextStyle(color: Colors.white70)), Text('Last chunk: ${lastChunkRisk.label}', style: const TextStyle(color: Colors.white54, fontSize: 12))])), SizedBox(width: 82, height: 82, child: Stack(alignment: Alignment.center, children: [CircularProgressIndicator(value: probability, strokeWidth: 8, backgroundColor: Colors.white10, valueColor: AlwaysStoppedAnimation(color)), Text('${(probability * 100).round()}%', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900))]))]),
      const SizedBox(height: 22),
      ClipRRect(borderRadius: BorderRadius.circular(99), child: LinearProgressIndicator(value: probability, minHeight: 10, backgroundColor: Colors.white10, valueColor: AlwaysStoppedAnimation(color))),
      const SizedBox(height: 12),
      Row(children: [Text('${(probability * 100).round()}% session risk', style: const TextStyle(color: Colors.white70, fontWeight: FontWeight.w700)), const Spacer(), Flexible(child: Text(finalDecision, textAlign: TextAlign.right, style: TextStyle(color: color, fontWeight: FontWeight.w800)))]),
      const SizedBox(height: 20),
      Container(padding: const EdgeInsets.all(16), decoration: BoxDecoration(color: Colors.white.withOpacity(.045), borderRadius: BorderRadius.circular(20), border: Border.all(color: C.border)), child: Row(children: [const Icon(Icons.phone_in_talk_outlined, color: Colors.white70), const SizedBox(width: 12), Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(phoneNumber.isEmpty ? 'No active caller' : phoneNumber, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)), Text('$numberStatus • $numberCategory', style: const TextStyle(color: Colors.white60))])), Text('$reportCount reports', style: const TextStyle(color: Colors.white60))])),
    ]));
  }
}

class Controls extends StatelessWidget {

  final bool active;
  final bool webrtcConnected;

  final VoidCallback onStart;
  final VoidCallback onStop;

  final Future<void> Function() initWebRTC;
  final Future<void> Function() stopWebRTC;

  final String webrtcStatus;

  final VoidCallback? onReport;

  const Controls({
    super.key,
    required this.active,
    required this.onStart,
    required this.onStop,
    required this.onReport,
    required this.webrtcConnected,
    required this.initWebRTC,
    required this.stopWebRTC,
    required this.webrtcStatus,
  });
  @override
  Widget build(BuildContext context) => AppCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Call Protection', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
        const SizedBox(height: 6),
        const Text('Sticky session risk prevents dropping back to Protected after one risky chunk.', style: TextStyle(color: Colors.white60, height: 1.4)),
        const SizedBox(height: 16),
        Row(children: [Expanded(child: FilledButton.icon(onPressed: active ? null : onStart, icon: Icon(active ? Icons.graphic_eq_rounded : Icons.play_arrow_rounded), label: Text(active ? 'Active' : 'Start'), style: FilledButton.styleFrom(minimumSize: const Size(double.infinity, 56), backgroundColor: C.purple, foregroundColor: Colors.white, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18))))), const SizedBox(width: 12), Expanded(child: OutlinedButton.icon(onPressed: active ? onStop : null, icon: const Icon(Icons.stop_rounded), label: const Text('Stop'), style: OutlinedButton.styleFrom(minimumSize: const Size(double.infinity, 56), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)))))]),
        const SizedBox(height: 10),
        const SizedBox(height: 10),

OutlinedButton.icon(
  onPressed: onReport,
  icon: const Icon(Icons.flag_outlined),
  label: const Text('Report Current Number'),
  style: OutlinedButton.styleFrom(
    minimumSize: const Size(double.infinity, 52),
    foregroundColor: C.danger,
    side: BorderSide(
      color: C.danger.withOpacity(.5),
    ),
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(18),
    ),
  ),
),

const SizedBox(height: 10),

FilledButton.icon(
  onPressed: webrtcConnected
      ? stopWebRTC
      : initWebRTC,

  icon: Icon(
    webrtcConnected
        ? Icons.stop_circle_outlined
        : Icons.wifi_calling_3,
  ),

  label: Text(
    webrtcConnected
        ? 'Stop WebRTC'
        : 'Start WebRTC',
  ),

  style: FilledButton.styleFrom(
    minimumSize: const Size(double.infinity, 52),
    backgroundColor: C.blue,
    foregroundColor: Colors.white,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(18),
    ),
  ),
),

const SizedBox(height: 10),

Container(
  width: double.infinity,
  padding: const EdgeInsets.all(14),
  decoration: BoxDecoration(
    color: Colors.white.withOpacity(.04),
    borderRadius: BorderRadius.circular(16),
    border: Border.all(color: C.border),
  ),
  child: Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [

      const Text(
        'WebRTC Status',
        style: TextStyle(
          fontWeight: FontWeight.w800,
        ),
      ),

      const SizedBox(height: 8),

      Text(
        webrtcStatus,
        style: const TextStyle(
          color: Colors.white70,
          height: 1.4,
        ),
      ),

      const SizedBox(height: 10),

      const Text(
        'Current experiment uses microphone MediaStream through WebRTC. Native SIM incoming call audio is not connected yet.',
        style: TextStyle(
          color: Colors.white54,
          fontSize: 12,
          height: 1.5,
        ),
      ),
    ],
  ),
),

]),
);
}

class MiniStat extends StatelessWidget {
  final String label; final int value; final IconData icon; final Color color;
  const MiniStat(this.label, this.value, this.icon, this.color, {super.key});
  @override
  Widget build(BuildContext context) => AppCard(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Icon(icon, color: color), const SizedBox(height: 10), Text('$value', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900)), Text(label, style: const TextStyle(color: Colors.white60))]));
}

class LiveSummary extends StatelessWidget {
  final String transcript, reason; final List<String> recommendations, signals; final int chunkScore, sessionScore; final RiskLevel risk;
  const LiveSummary({super.key, required this.transcript, required this.reason, required this.recommendations, required this.signals, required this.chunkScore, required this.sessionScore, required this.risk});
  @override
  Widget build(BuildContext context) => AppCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Live Summary', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
        const SizedBox(height: 14),
        Row(children: [Expanded(child: Pill('Chunk', '$chunkScore')), const SizedBox(width: 10), Expanded(child: Pill('Session', '$sessionScore')), const SizedBox(width: 10), Expanded(child: Pill('Risk', risk.label))]),
        const SizedBox(height: 16), const Text('Transcript', style: TextStyle(fontWeight: FontWeight.w800)), const SizedBox(height: 8),
        Container(width: double.infinity, constraints: const BoxConstraints(minHeight: 90), padding: const EdgeInsets.all(14), decoration: BoxDecoration(color: Colors.black.withOpacity(.22), borderRadius: BorderRadius.circular(18), border: Border.all(color: C.border)), child: Text(transcript, style: const TextStyle(color: Colors.white70, height: 1.5))),
        const SizedBox(height: 16), const Text('Why it was flagged', style: TextStyle(fontWeight: FontWeight.w800)), const SizedBox(height: 8), Text(reason, style: const TextStyle(color: Colors.white70, height: 1.5)),
        if (signals.isNotEmpty) ...[const SizedBox(height: 14), Wrap(spacing: 8, runSpacing: 8, children: signals.map((s) => Chip(label: Text(s), backgroundColor: risk.color.withOpacity(.12), side: BorderSide(color: risk.color.withOpacity(.25)))).toList())],
        if (recommendations.isNotEmpty) ...[const SizedBox(height: 16), const Text('Recommended action', style: TextStyle(fontWeight: FontWeight.w800)), const SizedBox(height: 8), ...recommendations.map((x) => Padding(padding: const EdgeInsets.only(bottom: 6), child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Icon(Icons.check_circle_outline, size: 18, color: risk.color), const SizedBox(width: 8), Expanded(child: Text(x, style: const TextStyle(color: Colors.white70, height: 1.4)))])))]
      ]));
}

class Pill extends StatelessWidget {
  final String label, value;
  const Pill(this.label, this.value, {super.key});
  @override
  Widget build(BuildContext context) => Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: Colors.white.withOpacity(.045), borderRadius: BorderRadius.circular(16), border: Border.all(color: C.border)), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(label, style: const TextStyle(fontSize: 12, color: Colors.white54)), const SizedBox(height: 6), Text(value, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800))]));
}

class ChartCard extends StatelessWidget {
  final List<RiskPoint> points; final Color color;
  const ChartCard({super.key, required this.points, required this.color});
  @override
  Widget build(BuildContext context) => AppCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [const Text('Risk Timeline', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900)), const SizedBox(height: 14), SizedBox(height: 170, width: double.infinity, child: points.length < 2 ? const Center(child: Text('Risk graph appears after multiple chunks.', style: TextStyle(color: Colors.white60))) : CustomPaint(painter: RiskChartPainter(points, color)))]));
}

class BreakdownCard extends StatelessWidget {
  final Map<String, double> values; final Color color;
  const BreakdownCard({super.key, required this.values, required this.color});
  @override
  Widget build(BuildContext context) => AppCard(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [const Text('AI Decision Breakdown', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900)), const SizedBox(height: 14), ...['keyword', 'pattern', 'urgency', 'overall'].map((k) => Bar(label: k, value: values[k] ?? 0, color: color))]));
}

class Bar extends StatelessWidget {
  final String label; final double value; final Color color;
  const Bar({super.key, required this.label, required this.value, required this.color});
  @override
  Widget build(BuildContext context) { final v = value.clamp(0.0, 1.0); return Padding(padding: const EdgeInsets.only(bottom: 13), child: Column(children: [Row(children: [Text(label, style: const TextStyle(fontWeight: FontWeight.w700)), const Spacer(), Text('${(v * 100).round()}%', style: const TextStyle(color: Colors.white60))]), const SizedBox(height: 7), ClipRRect(borderRadius: BorderRadius.circular(99), child: LinearProgressIndicator(value: v, minHeight: 8, backgroundColor: Colors.white10, valueColor: AlwaysStoppedAnimation(color))) ])); }
}

class LogsPage extends StatelessWidget {
  final List<CallLogItem> logs;
  const LogsPage({super.key, required this.logs});
  @override
  Widget build(BuildContext context) => SimplePage(title: 'Call Logs', empty: logs.isEmpty, emptyText: 'No call logs yet.', child: ListView.separated(padding: const EdgeInsets.all(18), itemCount: logs.length, separatorBuilder: (_, __) => const SizedBox(height: 12), itemBuilder: (_, i) { final x = logs[i]; return AppCard(child: ListTile(contentPadding: EdgeInsets.zero, leading: const Icon(Icons.phone), title: Text(x.number, style: const TextStyle(fontWeight: FontWeight.w800)), subtitle: Text('${x.status}\n${fmt(x.time)}', style: const TextStyle(color: Colors.white60)), isThreeLine: true)); }));
}

class ReportsPage extends StatelessWidget {
  final List<ReportedNumber> reports;
  const ReportsPage({super.key, required this.reports});
  @override
  Widget build(BuildContext context) => SimplePage(title: 'Reported Numbers', empty: reports.isEmpty, emptyText: 'No reported numbers yet.', child: ListView.separated(padding: const EdgeInsets.all(18), itemCount: reports.length, separatorBuilder: (_, __) => const SizedBox(height: 12), itemBuilder: (_, i) { final x = reports[i]; return AppCard(child: ListTile(contentPadding: EdgeInsets.zero, leading: const Icon(Icons.flag_outlined, color: C.danger), title: Text(x.number, style: const TextStyle(fontWeight: FontWeight.w800)), subtitle: Text('${x.status} • ${fmt(x.time)}', style: const TextStyle(color: Colors.white60)))); }));
}

class AnalyticsPage extends StatefulWidget { const AnalyticsPage({super.key}); @override State<AnalyticsPage> createState() => _AnalyticsPageState(); }
class _AnalyticsPageState extends State<AnalyticsPage> {
  Map<String, dynamic> heatmap = {}; bool loading = false;
  @override void initState() { super.initState(); load(); }
  Future<void> load() async { setState(() => loading = true); try { final res = await http.get(Uri.parse(Api.heatmap)); setState(() => heatmap = jsonDecode(res.body) as Map<String, dynamic>); } catch (_) { setState(() => heatmap = {}); } finally { setState(() => loading = false); } }
  @override Widget build(BuildContext context) => Scaffold(backgroundColor: C.bg, appBar: AppBar(backgroundColor: C.bg, title: const Text('Analytics', style: TextStyle(fontWeight: FontWeight.w900)), actions: [IconButton(onPressed: load, icon: const Icon(Icons.refresh_rounded))]), body: loading ? const Center(child: CircularProgressIndicator()) : heatmap.isEmpty ? const Center(child: Text('No analytics yet.', style: TextStyle(color: Colors.white60))) : ListView.separated(padding: const EdgeInsets.all(18), itemCount: heatmap.length, separatorBuilder: (_, __) => const SizedBox(height: 12), itemBuilder: (_, i) { final e = heatmap.entries.elementAt(i); final d = e.value as Map; return AppCard(child: ListTile(contentPadding: EdgeInsets.zero, leading: const Icon(Icons.location_on_outlined), title: Text('Prefix: ${e.key}', style: const TextStyle(fontWeight: FontWeight.w800)), subtitle: Text('Total: ${d['total']} • High: ${d['high']} • Suspicious: ${d['suspicious']} • Safe: ${d['safe']}', style: const TextStyle(color: Colors.white60)))); }));
}

class SimplePage extends StatelessWidget {
  final String title, emptyText; final bool empty; final Widget child;
  const SimplePage({super.key, required this.title, required this.empty, required this.emptyText, required this.child});
  @override Widget build(BuildContext context) => Scaffold(backgroundColor: C.bg, appBar: AppBar(backgroundColor: C.bg, title: Text(title, style: const TextStyle(fontWeight: FontWeight.w900))), body: empty ? Center(child: Text(emptyText, style: const TextStyle(color: Colors.white60))) : child);
}

class AppCard extends StatelessWidget {
  final Widget child; final EdgeInsetsGeometry padding;
  const AppCard({super.key, required this.child, this.padding = const EdgeInsets.all(18)});
  @override Widget build(BuildContext context) => Container(padding: padding, decoration: BoxDecoration(color: C.card, borderRadius: BorderRadius.circular(26), border: Border.all(color: C.border), boxShadow: [BoxShadow(color: Colors.black.withOpacity(.24), blurRadius: 22, offset: const Offset(0, 12))]), child: child);
}

class RiskChartPainter extends CustomPainter {
  final List<RiskPoint> points; final Color color;
  RiskChartPainter(this.points, this.color);
  @override void paint(Canvas canvas, Size size) {
    final grid = Paint()..color = Colors.white12..strokeWidth = 1;
    for (int i = 0; i <= 4; i++) { final y = size.height * i / 4; canvas.drawLine(Offset(0, y), Offset(size.width, y), grid); }
    if (points.length < 2) return;
    final path = Path(); final maxX = math.max(points.length - 1, 1);
    for (int i = 0; i < points.length; i++) { final x = size.width * (i / maxX); final y = size.height - (points[i].score.clamp(0, 1) * size.height); if (i == 0) { path.moveTo(x, y); } else { path.lineTo(x, y); } }
    canvas.drawPath(path, Paint()..color = color..strokeWidth = 3.5..style = PaintingStyle.stroke..strokeCap = StrokeCap.round);
    for (int i = 0; i < points.length; i++) { final x = size.width * (i / maxX); final y = size.height - (points[i].score.clamp(0, 1) * size.height); canvas.drawCircle(Offset(x, y), points[i].risk == RiskLevel.high ? 6 : 4.5, Paint()..color = points[i].risk.color); }
  }
  @override bool shouldRepaint(covariant RiskChartPainter oldDelegate) => oldDelegate.points.length != points.length || oldDelegate.color != color;
}

String fmt(DateTime d) => '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';