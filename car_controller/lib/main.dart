import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

void main() => runApp(const CarControllerApp());

class CarControllerApp extends StatelessWidget {
  const CarControllerApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Car Controller',
        debugShowCheckedModeBanner: false,
        theme: ThemeData.dark().copyWith(
          scaffoldBackgroundColor: const Color(0xFF0A0A0F),
          colorScheme: const ColorScheme.dark(
            primary: Color(0xFF00E5FF),
            secondary: Color(0xFFFF6B35),
            surface: Color(0xFF12121A),
          ),
        ),
        home: const SplashScreen(),
      );
}

// ─── Settings / Splash ───────────────────────────────────────────────────────
class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});
  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  final _ipCtrl   = TextEditingController(text: '192.168.1.100');
  final _ssidCtrl = TextEditingController(text: 'YourWiFiSSID');
  final _passCtrl = TextEditingController(text: '');
  final _portCtrl = TextEditingController(text: '80');

  bool _isConnecting  = false;
  bool _isDiscovering = false;
  bool _showPass      = false;
  String _statusMsg   = '';

  late AnimationController _anim;
  late Animation<double> _pulse;

  @override
  void initState() {
    super.initState();
    _anim = AnimationController(vsync: this, duration: const Duration(seconds: 2))
      ..repeat(reverse: true);
    _pulse = Tween<double>(begin: 0.85, end: 1.0)
        .animate(CurvedAnimation(parent: _anim, curve: Curves.easeInOut));
    _loadPrefs();
  }

  Future<void> _loadPrefs() async {
    final p = await SharedPreferences.getInstance();
    setState(() {
      _ssidCtrl.text = p.getString('wifi_ssid') ?? 'YourWiFiSSID';
      _passCtrl.text = p.getString('wifi_pass') ?? '';
      _ipCtrl.text   = p.getString('esp32_ip')  ?? '192.168.1.100';
      _portCtrl.text = p.getString('esp32_port') ?? '80';
    });
  }

  Future<void> _savePrefs() async {
    final p = await SharedPreferences.getInstance();
    await p.setString('wifi_ssid', _ssidCtrl.text.trim());
    await p.setString('wifi_pass', _passCtrl.text.trim());
    await p.setString('esp32_ip',  _ipCtrl.text.trim());
    await p.setString('esp32_port', _portCtrl.text.trim());
  }

  // ── UDP broadcast discovery ────────────────────────────────────────────────
  Future<void> _discoverEsp32() async {
    setState(() {
      _isDiscovering = true;
      _statusMsg = 'Scanning network for ESP32…';
    });
    try {
      final sock = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      sock.broadcastEnabled = true;
      sock.send(utf8.encode('DISCOVER_CAR'),
          InternetAddress('255.255.255.255'), 4444);

      final comp = Completer<String?>();
      sock.listen((e) {
        if (e == RawSocketEvent.read) {
          final dg = sock.receive();
          if (dg != null && !comp.isCompleted) {
            try {
              final map = jsonDecode(utf8.decode(dg.data)) as Map;
              comp.complete(map['ip'] as String?);
            } catch (_) {}
          }
        }
      });
      Future.delayed(const Duration(seconds: 4),
          () { if (!comp.isCompleted) comp.complete(null); });

      final ip = await comp.future;
      sock.close();

      if (ip != null) {
        setState(() {
          _ipCtrl.text = ip;
          _statusMsg = '✓ Found ESP32 at $ip';
        });
      } else {
        setState(() =>
            _statusMsg = 'Not found – make sure phone & ESP32 share same WiFi');
      }
    } catch (e) {
      setState(() => _statusMsg = 'Discovery error: $e');
    } finally {
      setState(() => _isDiscovering = false);
    }
  }

  // ── HTTP connect ───────────────────────────────────────────────────────────
  Future<void> _connect() async {
    setState(() { _isConnecting = true; _statusMsg = 'Connecting…'; });
    await _savePrefs();
    final url = Uri.parse(
        'http://${_ipCtrl.text.trim()}:${_portCtrl.text.trim()}/ping');
    try {
      final res = await http.get(url).timeout(const Duration(seconds: 4));
      if (res.statusCode == 200 && mounted) {
        Navigator.of(context).pushReplacement(MaterialPageRoute(
          builder: (_) => ControllerScreen(
              ip: _ipCtrl.text.trim(), port: _portCtrl.text.trim()),
        ));
      } else {
        setState(() => _statusMsg = 'HTTP error ${res.statusCode}');
      }
    } on TimeoutException {
      setState(() => _statusMsg = 'Timeout – check IP or use Auto-Discover');
    } catch (e) {
      setState(() => _statusMsg = 'Failed: $e');
    } finally {
      setState(() => _isConnecting = false);
    }
  }

  @override
  void dispose() {
    _anim.dispose();
    _ipCtrl.dispose(); _ssidCtrl.dispose();
    _passCtrl.dispose(); _portCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 20),
          child: Column(children: [
            const SizedBox(height: 24),
            // Logo
            ScaleTransition(
              scale: _pulse,
              child: Container(
                width: 120, height: 120,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(colors: [
                    const Color(0xFF00E5FF).withOpacity(0.22),
                    Colors.transparent,
                  ]),
                  border: Border.all(
                      color: const Color(0xFF00E5FF).withOpacity(0.55), width: 2),
                ),
                child: const Icon(Icons.directions_car_rounded,
                    size: 65, color: Color(0xFF00E5FF)),
              ),
            ),
            const SizedBox(height: 16),
            ShaderMask(
              shaderCallback: (r) => const LinearGradient(
                colors: [Color(0xFF00E5FF), Color(0xFFFF6B35)],
              ).createShader(r),
              child: const Text('CAR CONTROLLER',
                  style: TextStyle(fontSize: 26, fontWeight: FontWeight.w900,
                      letterSpacing: 4, color: Colors.white)),
            ),
            const SizedBox(height: 4),
            Text('ESP32 WiFi Motor Control',
                style: TextStyle(
                    color: Colors.white.withOpacity(0.4), fontSize: 12)),
            const SizedBox(height: 28),

            // ── Card ──────────────────────────────────────────────────────────
            Container(
              padding: const EdgeInsets.all(22),
              decoration: BoxDecoration(
                color: const Color(0xFF12121A),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                    color: const Color(0xFF00E5FF).withOpacity(0.18)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [

                  // ── WiFi section ────────────────────────────────────────────
                  _label('WIFI NETWORK'),
                  const SizedBox(height: 8),
                  _field(_ssidCtrl, 'WiFi SSID', 'e.g. HomeWiFi', Icons.wifi),
                  const SizedBox(height: 10),
                  _field(_passCtrl, 'WiFi Password', 'your password',
                      Icons.lock_outline,
                      obscure: !_showPass,
                      suffix: IconButton(
                        icon: Icon(
                            _showPass ? Icons.visibility_off : Icons.visibility,
                            color: const Color(0xFF00E5FF).withOpacity(0.6),
                            size: 20),
                        onPressed: () => setState(() => _showPass = !_showPass),
                      )),

                  // Info banner
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFF00E5FF).withOpacity(0.06),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                          color: const Color(0xFF00E5FF).withOpacity(0.2)),
                    ),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                      const Icon(Icons.info_outline,
                          color: Color(0xFF00E5FF), size: 15),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '1. Connect your phone to this WiFi in phone Settings\n'
                          '2. Tap Auto-Discover to find the ESP32 IP\n'
                          '3. Tap Connect',
                          style: TextStyle(
                              color: Colors.white.withOpacity(0.55),
                              fontSize: 11, height: 1.5),
                        ),
                      ),
                    ]),
                  ),

                  const SizedBox(height: 18),
                  _label('ESP32 CONNECTION'),
                  const SizedBox(height: 8),

                  // IP + Port row
                  Row(children: [
                    Expanded(
                      flex: 3,
                      child: _field(_ipCtrl, 'IP Address', '192.168.1.100',
                          Icons.lan, keyType: TextInputType.number),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _field(_portCtrl, 'Port', '80',
                          Icons.numbers, keyType: TextInputType.number),
                    ),
                  ]),
                  const SizedBox(height: 10),

                  // Auto-Discover button
                  SizedBox(
                    width: double.infinity,
                    height: 46,
                    child: OutlinedButton.icon(
                      onPressed: _isDiscovering ? null : _discoverEsp32,
                      style: OutlinedButton.styleFrom(
                        side: BorderSide(
                            color: const Color(0xFF00E5FF).withOpacity(0.6)),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12)),
                      ),
                      icon: _isDiscovering
                          ? const SizedBox(width: 16, height: 16,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Color(0xFF00E5FF)))
                          : const Icon(Icons.search,
                              color: Color(0xFF00E5FF), size: 18),
                      label: Text(
                        _isDiscovering ? 'SCANNING…' : 'AUTO-DISCOVER IP',
                        style: const TextStyle(
                            color: Color(0xFF00E5FF),
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.5, fontSize: 12),
                      ),
                    ),
                  ),

                  const SizedBox(height: 18),

                  // Status
                  if (_statusMsg.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Row(children: [
                        Icon(
                          _statusMsg.startsWith('✓')
                              ? Icons.check_circle_outline
                              : _statusMsg.contains('Found')
                                  ? Icons.check_circle_outline
                                  : Icons.info_outline,
                          size: 15,
                          color: _statusMsg.startsWith('✓') ||
                                  _statusMsg.contains('Found')
                              ? const Color(0xFF4CAF50)
                              : _statusMsg.contains('Connecting') ||
                                      _statusMsg.contains('Scanning')
                                  ? const Color(0xFF00E5FF)
                                  : const Color(0xFFFF6B35),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(_statusMsg,
                              style: TextStyle(
                                  fontSize: 12,
                                  color: _statusMsg.startsWith('✓') ||
                                          _statusMsg.contains('Found')
                                      ? const Color(0xFF4CAF50)
                                      : _statusMsg.contains('Connecting') ||
                                              _statusMsg.contains('Scanning')
                                          ? const Color(0xFF00E5FF)
                                          : const Color(0xFFFF6B35))),
                        ),
                      ]),
                    ),

                  // Connect button
                  SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: ElevatedButton(
                      onPressed: _isConnecting ? null : _connect,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF00E5FF),
                        foregroundColor: const Color(0xFF0A0A0F),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14)),
                      ),
                      child: _isConnecting
                          ? const SizedBox(width: 20, height: 20,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2.5,
                                  color: Color(0xFF0A0A0F)))
                          : const Text('CONNECT',
                              style: TextStyle(fontWeight: FontWeight.w800,
                                  fontSize: 14, letterSpacing: 2)),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Text('Phone & ESP32 must be on the same WiFi network',
                textAlign: TextAlign.center,
                style: TextStyle(
                    color: Colors.white.withOpacity(0.28), fontSize: 11)),
          ]),
        ),
      ),
    );
  }

  Widget _label(String t) => Text(t,
      style: const TextStyle(color: Color(0xFF00E5FF), fontSize: 10,
          fontWeight: FontWeight.w700, letterSpacing: 1.5));

  Widget _field(
    TextEditingController ctrl,
    String label,
    String hint,
    IconData icon, {
    TextInputType keyType = TextInputType.text,
    bool obscure = false,
    Widget? suffix,
  }) =>
      TextField(
        controller: ctrl,
        keyboardType: keyType,
        obscureText: obscure,
        style: const TextStyle(color: Colors.white, fontSize: 14),
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          prefixIcon: Icon(icon, color: const Color(0xFF00E5FF), size: 18),
          suffixIcon: suffix,
          labelStyle: TextStyle(
              color: Colors.white.withOpacity(0.4), fontSize: 12),
          hintStyle: TextStyle(
              color: Colors.white.withOpacity(0.18), fontSize: 12),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide(
                color: const Color(0xFF00E5FF).withOpacity(0.22)),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide:
                const BorderSide(color: Color(0xFF00E5FF), width: 1.5),
          ),
          filled: true,
          fillColor: const Color(0xFF0A0A0F),
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
        ),
      );
}

// ─── Controller Screen ────────────────────────────────────────────────────────
class ControllerScreen extends StatefulWidget {
  final String ip, port;
  const ControllerScreen({super.key, required this.ip, required this.port});
  @override
  State<ControllerScreen> createState() => _ControllerScreenState();
}

class _ControllerScreenState extends State<ControllerScreen>
    with TickerProviderStateMixin {
  String _currentCmd = 'STOP';
  bool _isSending = false;
  // BTS7960: stall threshold ~80, default 180
  int _speed = 180;
  String _lastStatus = 'Idle';
  bool _connected = true;
  String? _activeDir;

  late AnimationController _glowCtrl;
  late Animation<double> _glowAnim;

  @override
  void initState() {
    super.initState();
    _glowCtrl = AnimationController(
        vsync: this, duration: const Duration(seconds: 2))
      ..repeat(reverse: true);
    _glowAnim = Tween<double>(begin: 0.5, end: 1.0).animate(
        CurvedAnimation(parent: _glowCtrl, curve: Curves.easeInOut));
  }

  @override
  void dispose() { _glowCtrl.dispose(); super.dispose(); }

  String get _base => 'http://${widget.ip}:${widget.port}';

  Future<void> _send(String cmd) async {
    if (_isSending) return;
    setState(() { _isSending = true; _currentCmd = cmd; _activeDir = cmd; });
    try {
      final res = await http
          .get(Uri.parse('$_base/cmd?dir=$cmd&speed=$_speed'))
          .timeout(const Duration(seconds: 3));
      setState(() {
        _lastStatus = res.statusCode == 200 ? 'OK' : 'ERR ${res.statusCode}';
        _connected  = res.statusCode == 200;
      });
    } on TimeoutException {
      setState(() { _lastStatus = 'Timeout'; _connected = false; });
    } catch (_) {
      setState(() { _lastStatus = 'Error'; _connected = false; });
    } finally {
      setState(() => _isSending = false);
    }
  }

  Future<void> _stop() async {
    setState(() => _activeDir = null);
    await _send('STOP');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Column(children: [
          _topBar(),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  _statusPanel(),
                  _speedSlider(),
                  _dpad(),
                  _stopBtn(),
                  const SizedBox(height: 4),
                ],
              ),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _topBar() => Container(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        decoration: BoxDecoration(
          color: const Color(0xFF12121A),
          border: Border(
              bottom: BorderSide(
                  color: const Color(0xFF00E5FF).withOpacity(0.15))),
        ),
        child: Row(children: [
          IconButton(
            icon: const Icon(Icons.arrow_back_ios_new,
                color: Color(0xFF00E5FF), size: 20),
            onPressed: () async { await _stop(); if (mounted) Navigator.pop(context); },
          ),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start,
                children: [
              const Text('CAR CONTROLLER',
                  style: TextStyle(color: Color(0xFF00E5FF), fontSize: 13,
                      fontWeight: FontWeight.w800, letterSpacing: 2)),
              Text('${widget.ip}:${widget.port}',
                  style: TextStyle(
                      color: Colors.white.withOpacity(0.35), fontSize: 10)),
            ]),
          ),
          AnimatedBuilder(
            animation: _glowAnim,
            builder: (_, __) => Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                color: (_connected ? const Color(0xFF00E5FF) : Colors.red)
                    .withOpacity(0.12 * _glowAnim.value),
                border: Border.all(
                  color: (_connected ? const Color(0xFF00E5FF) : Colors.red)
                      .withOpacity(0.6 * _glowAnim.value),
                ),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Container(width: 6, height: 6,
                    decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: _connected
                            ? const Color(0xFF00E5FF)
                            : Colors.red)),
                const SizedBox(width: 5),
                Text(_connected ? 'ONLINE' : 'OFFLINE',
                    style: TextStyle(
                        color: _connected
                            ? const Color(0xFF00E5FF)
                            : Colors.red,
                        fontSize: 10, fontWeight: FontWeight.w700,
                        letterSpacing: 1)),
              ]),
            ),
          ),
        ]),
      );

  Widget _statusPanel() => Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: const Color(0xFF12121A),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0xFF00E5FF).withOpacity(0.15)),
        ),
        child: Row(mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
          _tile('DIRECTION', _currentCmd, const Color(0xFF00E5FF)),
          Container(width: 1, height: 36, color: Colors.white12),
          _tile('SPEED', '$_speed/255', const Color(0xFFFF6B35)),
          Container(width: 1, height: 36, color: Colors.white12),
          _tile('STATUS', _lastStatus,
              _lastStatus == 'OK'
                  ? const Color(0xFF4CAF50)
                  : const Color(0xFFFF6B35)),
        ]),
      );

  Widget _tile(String label, String val, Color c) => Column(children: [
        Text(label,
            style: TextStyle(color: Colors.white.withOpacity(0.3),
                fontSize: 9, fontWeight: FontWeight.w600, letterSpacing: 1)),
        const SizedBox(height: 5),
        Text(val, style: TextStyle(color: c, fontSize: 13,
            fontWeight: FontWeight.w800)),
      ]);

  Widget _speedSlider() => Column(children: [
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('SPEED',
                style: TextStyle(color: const Color(0xFFFF6B35).withOpacity(0.8),
                    fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 2)),
            Text('12V · 100RPM · BTS7960 · MIN 80',
                style: TextStyle(
                    color: Colors.white.withOpacity(0.25), fontSize: 9)),
          ]),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text('${((_speed / 255) * 100).toInt()}%',
                style: const TextStyle(color: Color(0xFFFF6B35),
                    fontSize: 13, fontWeight: FontWeight.w700)),
            Text('PWM $_speed / 255',
                style: TextStyle(
                    color: Colors.white.withOpacity(0.25), fontSize: 9)),
          ]),
        ]),
        const SizedBox(height: 6),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            activeTrackColor: const Color(0xFFFF6B35),
            inactiveTrackColor: const Color(0xFFFF6B35).withOpacity(0.15),
            thumbColor: const Color(0xFFFF6B35),
            overlayColor: const Color(0xFFFF6B35).withOpacity(0.1),
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 10),
            trackHeight: 4,
          ),
          child: Slider(
            value: _speed.toDouble(),
            min: 80,
            max: 255,
            divisions: 35,
            onChanged: (v) => setState(() => _speed = v.toInt()),
          ),
        ),
      ]);

  Widget _dpad() {
    const sz = 78.0;
    return SizedBox(
      width: 255, height: 255,
      child: Stack(alignment: Alignment.center, children: [
        Container(
          width: 255, height: 255,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: const Color(0xFF12121A),
            border: Border.all(
                color: const Color(0xFF00E5FF).withOpacity(0.12), width: 1.5),
          ),
        ),
        Positioned(top: 10,
            child: _dBtn(Icons.keyboard_arrow_up_rounded, 'FORWARD', sz)),
        Positioned(bottom: 10,
            child: _dBtn(Icons.keyboard_arrow_down_rounded, 'BACKWARD', sz)),
        Positioned(left: 10,
            child: _dBtn(Icons.keyboard_arrow_left_rounded, 'LEFT', sz)),
        Positioned(right: 10,
            child: _dBtn(Icons.keyboard_arrow_right_rounded, 'RIGHT', sz)),
        Container(
          width: 44, height: 44,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: const Color(0xFF0A0A0F),
            border: Border.all(
                color: const Color(0xFF00E5FF).withOpacity(0.3)),
          ),
          child: Icon(Icons.circle, size: 10,
              color: const Color(0xFF00E5FF).withOpacity(0.5)),
        ),
      ]),
    );
  }

  Widget _dBtn(IconData icon, String cmd, double sz) {
    final active = _activeDir == cmd;
    return GestureDetector(
      onTapDown: (_) => _send(cmd),
      onTapUp: (_) => _stop(),
      onTapCancel: () => _stop(),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        width: sz, height: sz,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          color: active
              ? const Color(0xFF00E5FF).withOpacity(0.2)
              : const Color(0xFF1A1A28),
          border: Border.all(
            color: active
                ? const Color(0xFF00E5FF)
                : const Color(0xFF00E5FF).withOpacity(0.2),
            width: active ? 2 : 1,
          ),
          boxShadow: active
              ? [BoxShadow(
                  color: const Color(0xFF00E5FF).withOpacity(0.3),
                  blurRadius: 16, spreadRadius: 2)]
              : [],
        ),
        child: Icon(icon, size: 36,
            color: active
                ? const Color(0xFF00E5FF)
                : Colors.white.withOpacity(0.55)),
      ),
    );
  }

  Widget _stopBtn() => GestureDetector(
        onTap: _stop,
        child: Container(
          width: double.infinity, height: 54,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            color: const Color(0xFFFF6B35).withOpacity(0.1),
            border: Border.all(
                color: const Color(0xFFFF6B35).withOpacity(0.6), width: 1.5),
          ),
          child: const Row(mainAxisAlignment: MainAxisAlignment.center,
              children: [
            Icon(Icons.stop_circle_rounded, color: Color(0xFFFF6B35), size: 22),
            SizedBox(width: 10),
            Text('STOP',
                style: TextStyle(color: Color(0xFFFF6B35),
                    fontWeight: FontWeight.w800, fontSize: 15, letterSpacing: 3)),
          ]),
        ),
      );
}
