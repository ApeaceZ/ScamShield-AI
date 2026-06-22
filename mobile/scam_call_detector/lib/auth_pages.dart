import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'auth_service.dart';

class LoginPage extends StatefulWidget {
  final void Function() onLoggedIn;
  const LoginPage({super.key, required this.onLoggedIn});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _phoneController = TextEditingController();
  final _authService = AuthService();
  bool _loading = false;
  String? _error;

  @override
  void dispose() {
    _phoneController.dispose();
    super.dispose();
  }

  String get _fullPhoneNumber {
    final digits = _phoneController.text.replaceAll(RegExp(r'\D'), '');
    if (digits.isEmpty) return '';
    final cleaned = digits.startsWith('0') ? digits.substring(1) : digits;
    return '+60$cleaned';
  }

  void _sendOtp() async {
    final phone = _fullPhoneNumber;
    if (phone.isEmpty || phone.length < 10) {
      setState(() => _error = 'Please enter a valid Malaysian phone number');
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
    });

    final result = await _authService.sendOtp(phone);

    if (!mounted) return;

    setState(() => _loading = false);

    if (result['success'] == true) {
      final otp = result['otp'] as String?;
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => VerifyOtpPage(
            phoneNumber: phone,
            onVerified: widget.onLoggedIn,
            devOtp: (otp != null && otp.isNotEmpty) ? otp : null,
          ),
        ),
      );
    } else {
      setState(() => _error = result['message'] as String?);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF07080D),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 40),
          children: [
            const SizedBox(height: 30),
            Container(
              width: 80,
              height: 80,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(28),
                gradient: const LinearGradient(
                  colors: [Color(0xFF8B5CF6), Color(0xFF4F46E5)],
                ),
              ),
              child: const Icon(Icons.shield_rounded, color: Colors.white, size: 44),
            ),
            const SizedBox(height: 30),
            const Text(
              'ScamShield AI',
              style: TextStyle(
                fontSize: 32,
                fontWeight: FontWeight.w900,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Protect yourself from scam calls.\nEnter your phone number to get started.',
              style: TextStyle(fontSize: 16, color: Colors.white60, height: 1.5),
            ),
            const SizedBox(height: 40),
            Container(
              decoration: BoxDecoration(
                color: const Color(0xFF11131B),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: const Color(0x22FFFFFF)),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: Row(
                children: [
                  const Text(
                    '+60 ',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const Icon(Icons.phone_outlined, color: Colors.white38, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _phoneController,
                      keyboardType: TextInputType.phone,
                      maxLength: 10,
                      style: const TextStyle(color: Colors.white, fontSize: 18),
                      decoration: const InputDecoration(
                        border: InputBorder.none,
                        hintText: '123456789',
                        hintStyle: TextStyle(color: Colors.white30),
                        counterText: '',
                        contentPadding: EdgeInsets.symmetric(vertical: 20),
                      ),
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                style: const TextStyle(color: Color(0xFFFF4D6D), fontSize: 14),
              ),
            ],
            const SizedBox(height: 24),
            FilledButton(
              onPressed: _loading ? null : _sendOtp,
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF8B5CF6),
                foregroundColor: Colors.white,
                minimumSize: const Size(double.infinity, 58),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18),
                ),
              ),
              child: _loading
                  ? const SizedBox(
                      width: 24,
                      height: 24,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.5,
                        color: Colors.white,
                      ),
                    )
                  : const Text(
                      'Send Verification Code',
                      style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                    ),
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: const Color(0xFFFFC857).withOpacity(0.08),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: const Color(0xFFFFC857).withOpacity(0.2),
                ),
              ),
              child: const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.info_outline, color: Color(0xFFFFC857), size: 20),
                      SizedBox(width: 8),
                      Text(
                        'How it works',
                        style: TextStyle(
                          color: Color(0xFFFFC857),
                          fontWeight: FontWeight.w700,
                          fontSize: 15,
                        ),
                      ),
                    ],
                  ),
                  SizedBox(height: 8),
                  Text(
                    'Enter your Malaysian phone number (e.g. 123456789). '
                    'A 6-digit code will be sent via WhatsApp using WaSender API.',
                    style: TextStyle(color: Colors.white60, fontSize: 13, height: 1.5),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class VerifyOtpPage extends StatefulWidget {
  final String phoneNumber;
  final VoidCallback onVerified;
  final String? devOtp; // OTP returned by backend in dev mode

  const VerifyOtpPage({
    super.key,
    required this.phoneNumber,
    required this.onVerified,
    this.devOtp,
  });

  @override
  State<VerifyOtpPage> createState() => _VerifyOtpPageState();
}

class _VerifyOtpPageState extends State<VerifyOtpPage> {
  final _otpControllers = List.generate(6, (_) => TextEditingController());
  final _focusNodes = List.generate(6, (_) => FocusNode());
  final _authService = AuthService();
  bool _loading = false;
  String? _error;
  int _timerSeconds = 300;
  bool _showDevOtp = false;

  @override
  void initState() {
    super.initState();
    _startTimer();
    // If backend returned OTP in dev mode, show it and auto-fill
    if (widget.devOtp != null && widget.devOtp!.length == 6) {
      _showDevOtp = true;
      Future.delayed(const Duration(milliseconds: 500), () {
        _autoFillOtp(widget.devOtp!);
      });
    }
  }

  void _autoFillOtp(String otp) {
    for (int i = 0; i < otp.length && i < 6; i++) {
      _otpControllers[i].text = otp[i];
    }
  }

  void _startTimer() {
    Future.delayed(const Duration(seconds: 1), () {
      if (mounted && _timerSeconds > 0) {
        setState(() => _timerSeconds--);
        _startTimer();
      }
    });
  }

  @override
  void dispose() {
    for (var c in _otpControllers) {
      c.dispose();
    }
    for (var f in _focusNodes) {
      f.dispose();
    }
    super.dispose();
  }

  String get _otp => _otpControllers.map((c) => c.text).join();

  void _verifyOtp() async {
    final otp = _otp;
    if (otp.length < 6) {
      setState(() => _error = 'Please enter the complete 6-digit code');
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
    });

    final result = await _authService.verifyOtp(widget.phoneNumber, otp);

    if (!mounted) return;

    setState(() => _loading = false);

    if (result['success'] == true) {
      Navigator.of(context).popUntil((route) => route.isFirst);
      widget.onVerified();
    } else {
      setState(() => _error = result['message'] as String?);
    }
  }

  void _onOtpChanged(int index, String value) {
    if (value.length == 1) {
      if (index < 5) {
        _focusNodes[index + 1].requestFocus();
      } else {
        _focusNodes[index].unfocus();
      }
    } else if (value.isEmpty && index > 0) {
      _focusNodes[index - 1].requestFocus();
    }
  }

  String get _formattedTimer {
    final min = (_timerSeconds ~/ 60).toString().padLeft(2, '0');
    final sec = (_timerSeconds % 60).toString().padLeft(2, '0');
    return '$min:$sec';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF07080D),
      appBar: AppBar(
        backgroundColor: const Color(0xFF07080D),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 10),
        children: [
          const Text(
            'Verify your number',
            style: TextStyle(
              fontSize: 28,
              fontWeight: FontWeight.w900,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 8),
          Text.rich(
            TextSpan(
              text: 'Enter the 6-digit code sent to ',
              style: const TextStyle(color: Colors.white60, fontSize: 16),
              children: [
                TextSpan(
                  text: widget.phoneNumber,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          // Dev mode OTP banner
          if (_showDevOtp && widget.devOtp != null) ...[
            const SizedBox(height: 20),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: const Color(0xFF3DDC97).withOpacity(0.1),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: const Color(0xFF3DDC97).withOpacity(0.3),
                ),
              ),
              child: Row(
                children: [
                  const Icon(Icons.code_rounded, color: Color(0xFF3DDC97), size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text(
                          'Dev Mode OTP',
                          style: TextStyle(
                            color: Color(0xFF3DDC97),
                            fontWeight: FontWeight.w700,
                            fontSize: 11,
                          ),
                        ),
                        const SizedBox(height: 2),
                        FittedBox(
                          child: Text(
                            widget.devOtp!,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 20,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 4,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  SizedBox(
                    width: 36,
                    height: 36,
                    child: IconButton(
                      padding: EdgeInsets.zero,
                      icon: const Icon(Icons.copy_rounded, color: Colors.white54, size: 18),
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: widget.devOtp!));
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text('OTP copied'),
                            duration: Duration(seconds: 1),
                          ),
                        );
                      },
                      tooltip: 'Copy OTP',
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 24),
          // OTP input fields
          SizedBox(
            width: double.infinity,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: List.generate(6, (index) {
                return Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(
                      right: index < 5 ? 6 : 0,
                    ),
                    child: SizedBox(
                      height: 56,
                      child: TextField(
                        controller: _otpControllers[index],
                        focusNode: _focusNodes[index],
                        keyboardType: TextInputType.number,
                        textAlign: TextAlign.center,
                        maxLength: 1,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 24,
                          fontWeight: FontWeight.w800,
                        ),
                        decoration: InputDecoration(
                          counterText: '',
                          filled: true,
                          fillColor: const Color(0xFF11131B),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: const BorderSide(
                              color: Color(0x22FFFFFF),
                            ),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: const BorderSide(
                              color: Color(0x22FFFFFF),
                            ),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: const BorderSide(
                              color: Color(0xFF8B5CF6),
                              width: 1.5,
                            ),
                          ),
                        ),
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                        ],
                        onChanged: (value) => _onOtpChanged(index, value),
                      ),
                    ),
                  ),
                );
              }),
            ),
          ),
          const SizedBox(height: 12),
          Center(
            child: Text(
              'Code expires in $_formattedTimer',
              style: TextStyle(
                color: _timerSeconds < 60
                    ? const Color(0xFFFF4D6D)
                    : Colors.white54,
                fontSize: 14,
              ),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Center(
              child: Text(
                _error!,
                style: const TextStyle(color: Color(0xFFFF4D6D), fontSize: 14),
              ),
            ),
          ],
          const SizedBox(height: 32),
          FilledButton(
            onPressed: _loading ? null : _verifyOtp,
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF8B5CF6),
              foregroundColor: Colors.white,
              minimumSize: const Size(double.infinity, 58),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
              ),
            ),
            child: _loading
                ? const SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.5,
                      color: Colors.white,
                    ),
                  )
                : const Text(
                    'Verify & Continue',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                  ),
          ),
          const SizedBox(height: 24),
          Center(
            child: TextButton(
              onPressed: _timerSeconds > 0
                  ? null
                  : () {
                      Navigator.pop(context);
                    },
              child: Text(
                'Resend code',
                style: TextStyle(
                  color: _timerSeconds > 0
                      ? Colors.white30
                      : const Color(0xFF8B5CF6),
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}