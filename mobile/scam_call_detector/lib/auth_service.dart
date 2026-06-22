import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class AuthService {
  static const String _baseUrl = 'https://kilogram-surfboard-senate.ngrok-free.dev';
  static const String _tokenKey = 'auth_token';
  static const String _phoneKey = 'auth_phone';

  // Singleton
  static final AuthService _instance = AuthService._();
  AuthService._();
  factory AuthService() => _instance;

  String? _token;
  String? _phone;

  String? get token => _token;
  String? get phone => _phone;
  bool get isLoggedIn => _token != null && _token!.isNotEmpty;

  /// Initialize from stored prefs
  Future<void> init() async {
    final prefs = await SharedPreferences.getInstance();
    _token = prefs.getString(_tokenKey);
    _phone = prefs.getString(_phoneKey);
  }

  /// Send OTP to phone number via WaSender
  Future<Map<String, dynamic>> sendOtp(String phoneNumber) async {
    try {
      final res = await http.post(
        Uri.parse('$_baseUrl/auth/send-otp'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'phone_number': phoneNumber}),
      );
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      if (res.statusCode == 200) {
        // Dev mode: backend may return OTP directly if WaSender is rate-limited or unconfigured
        final otp = body['otp'] as String?;
        return {
          'success': true,
          'message': body['message'] ?? 'OTP sent',
          'phone': phoneNumber,
          'otp': otp ?? '',
        };
      } else if (res.statusCode == 429) {
        final remaining = body['retry_after'];
        final otp = body['otp'] as String?;
        return {
          'success': true, // still true so dev can use the OTP
          'message': remaining != null
              ? 'Please wait $remaining seconds'
              : (body['detail'] ?? 'Please wait'),
          'phone': phoneNumber,
          'otp': otp ?? '',
        };
      } else {
        return {'success': false, 'message': body['detail'] ?? 'Failed to send OTP', 'otp': ''};
      }
    } catch (e) {
      return {'success': false, 'message': 'Connection error: $e', 'otp': ''};
    }
  }

  /// Verify OTP and login/register
  Future<Map<String, dynamic>> verifyOtp(String phoneNumber, String otp) async {
    try {
      final res = await http.post(
        Uri.parse('$_baseUrl/auth/verify-otp'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'phone_number': phoneNumber, 'otp': otp}),
      );
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      if (res.statusCode == 200) {
        _token = body['token'] as String;
        _phone = body['phone'] as String;
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_tokenKey, _token!);
        await prefs.setString(_phoneKey, _phone!);
        return {
          'success': true,
          'message': 'Verified successfully',
          'is_new_user': body['is_new_user'] == true,
        };
      } else {
        return {'success': false, 'message': body['detail'] ?? 'Verification failed'};
      }
    } catch (e) {
      return {'success': false, 'message': 'Connection error: $e'};
    }
  }

  /// Logout
  Future<void> logout() async {
    _token = null;
    _phone = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_tokenKey);
    await prefs.remove(_phoneKey);
  }

  /// Get authorization headers
  Map<String, String> get authHeaders {
    if (_token != null) {
      return {'x-api-key': _token!};
    }
    return {};
  }
}