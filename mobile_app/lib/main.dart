import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:http/http.dart' as http;
import 'package:qr_flutter/qr_flutter.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

// ═══════════════════════════════════════════════════════════
//  PALETA DARK BLUE
// ═══════════════════════════════════════════════════════════

class AppColors {
  static const background = Color(0xFF0B1120);
  static const surface = Color(0xFF151E32);
  static const surfaceLight = Color(0xFF1E293B);
  static const primary = Color(0xFF3B82F6);
  static const primaryLight = Color(0xFF60A5FA);
  static const accent = Color(0xFF22D3EE);
  static const textPrimary = Color(0xFFF1F5F9);
  static const textSecondary = Color(0xFF94A3B8);
  static const textMuted = Color(0xFF64748B);
  static const success = Color(0xFF34D399);
  static const error = Color(0xFFF87171);
  static const divider = Color(0xFF1E293B);
  static const codeBg = Color(0xFF0F172A);
}

// ═══════════════════════════════════════════════════════════
//  ANIMACIONES GLOBALES
// ═══════════════════════════════════════════════════════════

const _kDur = Duration(milliseconds: 400);
const _kCurve = Curves.easeInOutCubic;

class FadePageRoute<T> extends PageRouteBuilder<T> {
  FadePageRoute({required WidgetBuilder builder})
      : super(
          pageBuilder: (ctx, __, ___) => builder(ctx),
          transitionDuration: const Duration(milliseconds: 600),
          reverseTransitionDuration: const Duration(milliseconds: 400),
          transitionsBuilder: (_, anim, __, child) {
            final c = CurvedAnimation(parent: anim, curve: _kCurve);
            return FadeTransition(
              opacity: Tween<double>(begin: 0, end: 1).animate(c),
              child: SlideTransition(
                position: Tween<Offset>(
                  begin: const Offset(0, 0.08),
                  end: Offset.zero,
                ).animate(c),
                child: child,
              ),
            );
          },
        );
}

class AnimatedListItem extends StatefulWidget {
  final Widget child;
  final int index;
  final Duration delay;
  const AnimatedListItem({super.key, required this.child, this.index = 0, this.delay = Duration.zero});

  @override
  State<AnimatedListItem> createState() => _AnimatedListItemState();
}

class _AnimatedListItemState extends State<AnimatedListItem>
    with SingleTickerProviderStateMixin {
  late AnimationController _c;
  late Animation<double> _fade;
  late Animation<double> _slide;
  late Animation<double> _scale;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 500));
    final curve = CurvedAnimation(parent: _c, curve: _kCurve);
    _fade = Tween<double>(begin: 0, end: 1).animate(curve);
    _slide = Tween<double>(begin: 40, end: 0).animate(curve);
    _scale = Tween<double>(begin: 0.96, end: 1).animate(curve);
    Future.delayed(widget.delay + Duration(milliseconds: widget.index * 60), () {
      if (mounted) _c.forward();
    });
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (_, child) => Opacity(
        opacity: _fade.value,
        child: Transform.translate(
          offset: Offset(0, _slide.value),
          child: Transform.scale(scale: _scale.value, child: child),
        ),
      ),
      child: widget.child,
    );
  }
}

// ═══════════════════════════════════════════════════════════
//  SERVICIOS: STORAGE + NOTIFICACIONES
// ═══════════════════════════════════════════════════════════

class StorageService {
  static final StorageService _instance = StorageService._internal();
  factory StorageService() => _instance;
  StorageService._internal();

  SharedPreferences? _prefs;

  Future<void> init() async {
    _prefs = await SharedPreferences.getInstance();
  }

  Future<void> saveHistory(String roomCode, List<Map<String, dynamic>> clipboard, List<Map<String, dynamic>> files) async {
    if (_prefs == null) return;
    await _prefs!.setString('history_clip_$roomCode', jsonEncode(clipboard));
    await _prefs!.setString('history_file_$roomCode', jsonEncode(files));
  }

  List<Map<String, dynamic>> loadClipboardHistory(String roomCode) {
    if (_prefs == null) return [];
    final raw = _prefs!.getString('history_clip_$roomCode');
    if (raw == null) return [];
    try {
      final list = jsonDecode(raw) as List;
      return list.cast<Map<String, dynamic>>();
    } catch (_) {
      return [];
    }
  }

  List<Map<String, dynamic>> loadFileHistory(String roomCode) {
    if (_prefs == null) return [];
    final raw = _prefs!.getString('history_file_$roomCode');
    if (raw == null) return [];
    try {
      final list = jsonDecode(raw) as List;
      return list.cast<Map<String, dynamic>>();
    } catch (_) {
      return [];
    }
  }

  Future<void> clearHistory(String roomCode) async {
    if (_prefs == null) return;
    await _prefs!.remove('history_clip_$roomCode');
    await _prefs!.remove('history_file_$roomCode');
  }
}

class NotificationService {
  static final NotificationService _instance = NotificationService._internal();
  factory NotificationService() => _instance;
  NotificationService._internal();

  final FlutterLocalNotificationsPlugin _plugin = FlutterLocalNotificationsPlugin();
  bool _ready = false;

  Future<void> init() async {
    const androidSettings = AndroidInitializationSettings('@mipmap/ic_launcher');
    final linuxSettings = LinuxInitializationSettings(
      defaultActionName: 'Open',
      defaultIcon: AssetsLinuxIcon('icons/app_icon.png'),
    );
    const iosSettings = DarwinInitializationSettings();
    final initSettings = InitializationSettings(
      android: androidSettings,
      iOS: iosSettings,
      linux: linuxSettings,
    );
    await _plugin.initialize(initSettings);
    _ready = true;
  }

  Future<void> show({required String title, required String body}) async {
    if (!_ready) return;
    const details = NotificationDetails(
      android: AndroidNotificationDetails(
        'syncbridge_channel',
        'SyncBridge',
        channelDescription: 'Notificaciones de SyncBridge',
        importance: Importance.high,
        priority: Priority.high,
      ),
      iOS: DarwinNotificationDetails(),
      linux: LinuxNotificationDetails(),
    );
    await _plugin.show(0, title, body, details);
  }
}

// ═══════════════════════════════════════════════════════════
//  MODELO
// ═══════════════════════════════════════════════════════════

class ServerInfo {
  final String name;
  final String host;
  final int port;
  final String? roomCode;
  final DateTime lastSeen;

  ServerInfo({
    required this.name,
    required this.host,
    required this.port,
    this.roomCode,
    required this.lastSeen,
  });
}

// ═══════════════════════════════════════════════════════════
//  MAIN
// ═══════════════════════════════════════════════════════════

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await StorageService().init();
  await NotificationService().init();
  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'SyncBridge',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: AppColors.background,
        colorScheme: const ColorScheme.dark(
          primary: AppColors.primary,
          secondary: AppColors.accent,
          surface: AppColors.surface,
          onPrimary: AppColors.textPrimary,
          onSurface: AppColors.textPrimary,
        ),
        cardTheme: CardTheme(
          color: AppColors.surface,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: const BorderSide(color: AppColors.divider, width: 1),
          ),
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: AppColors.background,
          elevation: 0,
          centerTitle: true,
          titleTextStyle: TextStyle(
            fontSize: 18, fontWeight: FontWeight.w600, color: AppColors.textPrimary, letterSpacing: 0.5,
          ),
        ),
        bottomNavigationBarTheme: const BottomNavigationBarThemeData(
          backgroundColor: AppColors.surface,
          selectedItemColor: AppColors.primaryLight,
          unselectedItemColor: AppColors.textMuted,
          type: BottomNavigationBarType.fixed,
          elevation: 8,
        ),
        elevatedButtonTheme: ElevatedButtonThemeData(
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.primary,
            foregroundColor: AppColors.textPrimary,
            elevation: 0,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
          ),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            foregroundColor: AppColors.primaryLight,
            side: const BorderSide(color: AppColors.primary, width: 1.5),
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
          ),
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: AppColors.surface,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: BorderSide.none,
          ),
          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          hintStyle: const TextStyle(color: AppColors.textMuted, fontSize: 14),
        ),
      ),
      home: const SplashScreen(),
    );
  }
}

// ═══════════════════════════════════════════════════════════
//  SPLASH SCREEN ANIMADA
// ═══════════════════════════════════════════════════════════

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with TickerProviderStateMixin {
  late AnimationController _logoCtrl;
  late AnimationController _barCtrl;
  late Animation<double> _logoScale;
  late Animation<double> _logoRot;
  late Animation<double> _logoFade;
  late Animation<double> _barAnim;

  @override
  void initState() {
    super.initState();
    _logoCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 1800));
    final lc = CurvedAnimation(parent: _logoCtrl, curve: Curves.easeOutCubic);
    _logoScale = Tween<double>(begin: 0.3, end: 1).animate(lc);
    _logoRot = Tween<double>(begin: -0.5, end: 0).animate(lc);
    _logoFade = Tween<double>(begin: 0, end: 1).animate(lc);

    _barCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 2000));
    _barAnim = Tween<double>(begin: 0, end: 1).animate(
      CurvedAnimation(parent: _barCtrl, curve: Curves.easeInOutCubic),
    );

    _logoCtrl.forward();
    Future.delayed(const Duration(milliseconds: 600), () => _barCtrl.forward());
    Future.delayed(const Duration(milliseconds: 2800), () {
      if (mounted) {
        Navigator.pushReplacement(context, FadePageRoute(builder: (_) => const WelcomeScreen()));
      }
    });
  }

  @override
  void dispose() {
    _logoCtrl.dispose();
    _barCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const SizedBox(height: 80),
              AnimatedBuilder(
                animation: _logoCtrl,
                builder: (_, child) {
                  final opacity = _logoFade.value.clamp(0.0, 1.0);
                  final scale = _logoScale.value;
                  final rot = _logoRot.value;
                  return Opacity(
                    opacity: opacity,
                    child: Transform.scale(
                      scale: scale,
                      child: Transform.rotate(
                        angle: rot,
                        child: child,
                      ),
                    ),
                  );
                },
                child: Container(
                  width: 100,
                  height: 100,
                  decoration: BoxDecoration(
                    color: AppColors.primary.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(26),
                    border: Border.all(
                      color: AppColors.primary.withValues(alpha: 0.3),
                      width: 1.5,
                    ),
                  ),
                  child: const Icon(Icons.sync_alt, size: 48, color: AppColors.primaryLight),
                ),
              ),
              const SizedBox(height: 28),
              FadeTransition(
                opacity: Tween<double>(begin: 0, end: 1).animate(
                  CurvedAnimation(parent: _logoCtrl, curve: const Interval(0.4, 1, curve: Curves.easeOutCubic)),
                ),
                child: const Text(
                  'SyncBridge',
                  style: TextStyle(
                    fontSize: 32,
                    fontWeight: FontWeight.bold,
                    color: AppColors.textPrimary,
                    letterSpacing: 1.5,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              FadeTransition(
                opacity: Tween<double>(begin: 0, end: 1).animate(
                  CurvedAnimation(parent: _logoCtrl, curve: const Interval(0.5, 1, curve: Curves.easeOutCubic)),
                ),
                child: Text(
                  'Sincroniza tus dispositivos',
                  style: TextStyle(
                    fontSize: 14,
                    color: AppColors.textMuted.withValues(alpha: 0.8),
                  ),
                ),
              ),
              const SizedBox(height: 48),
              SizedBox(
                width: 200,
                child: AnimatedBuilder(
                  animation: _barCtrl,
                  builder: (_, __) {
                    return ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: _barAnim.value.clamp(0.0, 1.0),
                        backgroundColor: AppColors.surface,
                        valueColor: const AlwaysStoppedAnimation(AppColors.primary),
                        minHeight: 6,
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 80),
            ],
          ),
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════
//  WELCOME SCREEN
// ═══════════════════════════════════════════════════════════

class WelcomeScreen extends StatefulWidget {
  const WelcomeScreen({super.key});

  @override
  State<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends State<WelcomeScreen>
    with SingleTickerProviderStateMixin {
  final _codeController = TextEditingController();
  bool _isConnecting = false;
  String? _error;

  // Código del servidor local
  ServerInfo? _localServer;
  String? _localCode;
  bool _isLoadingServer = true;
  Timer? _refreshTimer;

  // Discovery UDP
  RawDatagramSocket? _discoverySocket;
  StreamSubscription? _discoverySubscription;
  final List<ServerInfo> _discovered = [];

  late AnimationController _logoAnim;
  late Animation<double> _logoScale;
  late Animation<double> _logoFade;

  @override
  void initState() {
    super.initState();
    _logoAnim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    );
    final curve = CurvedAnimation(parent: _logoAnim, curve: _kCurve);
    _logoScale = Tween<double>(begin: 0.6, end: 1).animate(curve);
    _logoFade = Tween<double>(begin: 0, end: 1).animate(curve);
    _logoAnim.forward();

    _fetchLocalServer();
    _startDiscovery();

    // Refrescar código cada 15 segundos
    _refreshTimer = Timer.periodic(const Duration(seconds: 15), (_) => _fetchLocalServer());
  }

  @override
  void dispose() {
    _discoverySubscription?.cancel();
    _discoverySocket?.close();
    _codeController.dispose();
    _logoAnim.dispose();
    _refreshTimer?.cancel();
    super.dispose();
  }

  Future<void> _fetchLocalServer() async {
    try {
      final response = await http
          .get(Uri.parse('http://localhost:8080/api/status'))
          .timeout(const Duration(seconds: 3));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        setState(() {
          _localCode = data['roomCode'] as String?;
          _localServer = ServerInfo(
            name: data['server'] ?? 'Mi PC',
            host: 'localhost',
            port: 8080,
            roomCode: _localCode,
            lastSeen: DateTime.now(),
          );
          _isLoadingServer = false;
        });
      }
    } catch (_) {
      setState(() => _isLoadingServer = false);
    }
  }

  Future<void> _startDiscovery() async {
    try {
      _discoverySocket = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4, 4545,
        reuseAddress: true, reusePort: true,
      );
      _discoverySocket!.joinMulticast(InternetAddress('224.0.0.251'));
      _discoverySubscription = _discoverySocket!.listen((event) {
        if (event != RawSocketEvent.read) return;
        final datagram = _discoverySocket!.receive();
        if (datagram == null) return;
        try {
          final data = jsonDecode(utf8.decode(datagram.data));
          if (data['type'] == 'dart_server_announce') {
            setState(() {
              _discovered.removeWhere((s) => s.name == data['name']);
              _discovered.add(ServerInfo(
                name: data['name'] ?? 'servidor',
                host: data['host'] ?? datagram.address.address,
                port: data['port'] ?? 8080,
                roomCode: data['roomCode'],
                lastSeen: DateTime.now(),
              ));
            });
          }
        } catch (_) {}
      });
    } catch (_) {}
  }

  Future<void> _connectToLocal() async {
    if (_localCode == null || _localServer == null) return;
    setState(() {
      _isConnecting = true;
      _error = null;
    });
    final ok = await _tryConnect(_localServer!, _localCode!);
    if (!ok) {
      setState(() {
        _isConnecting = false;
        _error = 'No se pudo conectar al servidor.';
      });
    }
  }

  Future<void> _connectByCode() async {
    final code = _codeController.text.trim().toUpperCase();
    if (code.length != 8) {
      setState(() => _error = 'El código debe tener 8 caracteres');
      return;
    }
    setState(() {
      _isConnecting = true;
      _error = null;
    });
    for (final server in _discovered) {
      if (server.roomCode == code) {
        final ok = await _tryConnect(server, code);
        if (ok) return;
      }
    }
    final ok = await _tryConnect(
      ServerInfo(name: 'local', host: 'localhost', port: 8080, lastSeen: DateTime.now()),
      code,
    );
    if (ok) return;
    setState(() {
      _isConnecting = false;
      _error = 'No se encontró ningún servidor con ese código.';
    });
  }

  Future<bool> _tryConnect(ServerInfo server, String code) async {
    try {
      final uri = Uri.parse('ws://${server.host}:${server.port}/ws');
      final channel = WebSocketChannel.connect(uri);
      await channel.ready.timeout(const Duration(seconds: 3));
      channel.sink.add(jsonEncode({'type': 'join', 'code': code}));

      await Future.delayed(const Duration(milliseconds: 800));
      _enterSession(channel, server, code);
      return true;
    } catch (_) {
      return false;
    }
  }

  void _enterSession(WebSocketChannel channel, ServerInfo server, String code) {
    if (!mounted) return;
    Navigator.pushReplacement(
      context,
      FadePageRoute(
        builder: (_) => SessionScreen(
          wsChannel: channel,
          server: server,
          roomCode: code,
        ),
      ),
    );
  }

  void _showQrDialog() {
    final code = _localCode ?? _codeController.text.trim().toUpperCase();
    if (code.length != 8) {
      setState(() => _error = 'No hay código disponible para mostrar');
      return;
    }
    showDialog(
      context: context,
      builder: (_) => QRShareDialog(code: code),
    );
  }

  Future<void> _scanQr() async {
    final result = await Navigator.push<String>(
      context,
      FadePageRoute(builder: (_) => const ScannerScreen()),
    );
    if (result != null && result.length == 8) {
      setState(() {
        _codeController.text = result.toUpperCase();
        _error = null;
      });
      _connectByCode();
    }
  }

  void _showSnack(String msg, {bool error = false}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg, style: const TextStyle(color: AppColors.textPrimary)),
        backgroundColor: error ? AppColors.error.withValues(alpha: 0.2) : AppColors.surfaceLight,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                // Logo
                Hero(
                  tag: 'appLogo',
                  child: AnimatedBuilder(
                    animation: _logoAnim,
                    builder: (_, child) {
                      return Opacity(
                        opacity: _logoFade.value,
                        child: Transform.scale(scale: _logoScale.value, child: child),
                      );
                    },
                    child: Container(
                      width: 64,
                      height: 64,
                      decoration: BoxDecoration(
                        color: AppColors.primary.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: AppColors.primary.withValues(alpha: 0.3), width: 1.5),
                      ),
                      child: const Icon(Icons.sync_alt, size: 32, color: AppColors.primaryLight),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                const Text(
                  'SyncBridge',
                  style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold, color: AppColors.textPrimary, letterSpacing: 1),
                ),
                const SizedBox(height: 32),

                // === SECCIÓN 1: CÓDIGO DE SALA (como "crear sala") ===
                if (_localCode != null) ...[
                  Container(
                    padding: const EdgeInsets.all(24),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: AppColors.primary.withValues(alpha: 0.3), width: 1.5),
                    ),
                    child: Column(
                      children: [
                        const Text(
                          'CÓDIGO DE SALA',
                          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppColors.textMuted, letterSpacing: 1.5),
                        ),
                        const SizedBox(height: 12),
                        // Código grande
                        AnimatedSwitcher(
                          duration: const Duration(milliseconds: 500),
                          transitionBuilder: (child, anim) {
                            return FadeTransition(
                              opacity: anim,
                              child: ScaleTransition(scale: Tween<double>(begin: 0.8, end: 1).animate(anim), child: child),
                            );
                          },
                          child: Text(
                            _localCode!,
                            key: ValueKey<String>(_localCode!),
                            style: const TextStyle(
                              fontSize: 42,
                              fontWeight: FontWeight.bold,
                              color: AppColors.primaryLight,
                              letterSpacing: 8,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        // Countdown
                        _buildCountdown(),
                        const SizedBox(height: 16),
                        Row(
                          children: [
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: _showQrDialog,
                                icon: const Icon(Icons.qr_code, size: 16),
                                label: const Text('QR', style: TextStyle(fontSize: 12)),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: () {
                                  Clipboard.setData(ClipboardData(text: _localCode!));
                                  _showSnack('📋 Código copiado');
                                },
                                icon: const Icon(Icons.copy, size: 16),
                                label: const Text('Copiar', style: TextStyle(fontSize: 12)),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  // Botón "Unirse a esta sala"
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      onPressed: _isConnecting ? null : _connectToLocal,
                      icon: _isConnecting
                          ? SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, valueColor: AlwaysStoppedAnimation(Colors.white)))
                          : const Icon(Icons.login, size: 18),
                      label: Text(_isConnecting ? 'Conectando...' : 'Unirse a esta sala'),
                      style: ElevatedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                    ),
                  ),
                  const SizedBox(height: 24),
                ] else if (_isLoadingServer) ...[
                  Container(
                    padding: const EdgeInsets.all(24),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: AppColors.divider),
                    ),
                    child: Column(
                      children: [
                        SizedBox(
                          width: 32,
                          height: 32,
                          child: CircularProgressIndicator(strokeWidth: 2, valueColor: AlwaysStoppedAnimation(AppColors.primary)),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          'Buscando servidor...',
                          style: TextStyle(fontSize: 14, color: AppColors.textMuted.withValues(alpha: 0.7)),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 24),
                ],

                // === SECCIÓN 2: UNIRSE CON CÓDIGO (como "entrar a sala") ===
                Row(
                  children: [
                    const Expanded(child: Divider(color: AppColors.divider)),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Text(
                        'O ingresa un código',
                        style: TextStyle(fontSize: 12, color: AppColors.textMuted.withValues(alpha: 0.7)),
                      ),
                    ),
                    const Expanded(child: Divider(color: AppColors.divider)),
                  ],
                ),
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: AppColors.divider),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'CÓDIGO DE SALA',
                        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppColors.textMuted, letterSpacing: 1.5),
                      ),
                      const SizedBox(height: 12),
                      TextField(
                        controller: _codeController,
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 26, fontWeight: FontWeight.bold, color: AppColors.textPrimary, letterSpacing: 8, fontFeatures: [FontFeature.tabularFigures()]),
                        maxLength: 8,
                        textCapitalization: TextCapitalization.characters,
                        decoration: InputDecoration(
                          counterText: '',
                          hintText: 'A3B7K9P2',
                          hintStyle: TextStyle(color: AppColors.textMuted.withValues(alpha: 0.3), fontSize: 26, letterSpacing: 8),
                        ),
                        onSubmitted: (_) => _connectByCode(),
                      ),
                      if (_error != null) ...[
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(color: AppColors.error.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(8)),
                          child: Text(_error!, style: const TextStyle(color: AppColors.error, fontSize: 13), textAlign: TextAlign.center),
                        ),
                      ],
                      const SizedBox(height: 16),
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton.icon(
                          onPressed: _isConnecting ? null : _connectByCode,
                          icon: _isConnecting
                              ? SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, valueColor: AlwaysStoppedAnimation(Colors.white)))
                              : const Icon(Icons.login, size: 18),
                          label: const Text('Entrar a la sala'),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 24),

                // Servidores descubiertos
                if (_discovered.isNotEmpty) ...[
                  Row(
                    children: [
                      const Expanded(child: Divider(color: AppColors.divider)),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Text(
                          'Servidores cercanos',
                          style: TextStyle(fontSize: 12, color: AppColors.textMuted.withValues(alpha: 0.7)),
                        ),
                      ),
                      const Expanded(child: Divider(color: AppColors.divider)),
                    ],
                  ),
                  const SizedBox(height: 16),
                  ..._discovered.asMap().entries.map((e) {
                    return AnimatedListItem(
                      index: e.key,
                      delay: const Duration(milliseconds: 200),
                      child: _buildDiscoveredCard(e.value),
                    );
                  }),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCountdown() {
    // Calcula cuánto queda antes de que rote (20s cycle)
    final seconds = DateTime.now().second % 20;
    final remaining = 20 - seconds;
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(Icons.timer_outlined, size: 14, color: AppColors.textMuted.withValues(alpha: 0.7)),
        const SizedBox(width: 4),
        Text(
          'Rota en ${remaining}s',
          style: TextStyle(fontSize: 12, color: AppColors.textMuted.withValues(alpha: 0.7)),
        ),
      ],
    );
  }

  Widget _buildDiscoveredCard(ServerInfo s) {
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: AppColors.primary.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(10),
          ),
          child: const Icon(Icons.computer, color: AppColors.primaryLight, size: 20),
        ),
        title: Text(s.name, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
        subtitle: Text('${s.host}:${s.port}', style: const TextStyle(fontSize: 12, color: AppColors.textMuted)),
        trailing: s.roomCode != null
            ? Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: AppColors.codeBg,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: AppColors.primary.withValues(alpha: 0.3),
                  ),
                ),
                child: Text(
                  s.roomCode!,
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                    color: AppColors.primaryLight,
                    letterSpacing: 1,
                  ),
                ),
              )
            : null,
        onTap: () {
          if (s.roomCode != null) {
            _codeController.text = s.roomCode!;
            _connectByCode();
          } else {
            _showSnack('Este servidor no tiene código de sala', error: true);
          }
        },
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════
//  DIALOG QR
// ═══════════════════════════════════════════════════════════

class QRShareDialog extends StatelessWidget {
  final String code;
  const QRShareDialog({super.key, required this.code});

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      title: const Text(
        'Escanea para unirte',
        textAlign: TextAlign.center,
        style: TextStyle(color: AppColors.textPrimary, fontSize: 18, fontWeight: FontWeight.w600),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
            ),
            child: QrImageView(
              data: code,
              version: QrVersions.auto,
              size: 220,
              backgroundColor: Colors.white,
              foregroundColor: AppColors.background,
            ),
          ),
          const SizedBox(height: 16),
          Text(
            code,
            style: const TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.bold,
              color: AppColors.textPrimary,
              letterSpacing: 4,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Comparte este QR o el código de arriba',
            style: TextStyle(fontSize: 12, color: AppColors.textMuted.withValues(alpha: 0.7)),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () {
            Clipboard.setData(ClipboardData(text: code));
            Navigator.pop(context);
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('Código copiado'),
                backgroundColor: AppColors.surfaceLight,
              ),
            );
          },
          child: const Text('Copiar código'),
        ),
        ElevatedButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cerrar'),
        ),
      ],
    );
  }
}

// ═══════════════════════════════════════════════════════════
//  SCANNER SCREEN (solo móvil)
// ═══════════════════════════════════════════════════════════

class ScannerScreen extends StatefulWidget {
  const ScannerScreen({super.key});

  @override
  State<ScannerScreen> createState() => _ScannerScreenState();
}

class _ScannerScreenState extends State<ScannerScreen> {
  String? _error;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text('Escanear QR'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new, color: AppColors.textSecondary),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: Stack(
        children: [
          MobileScanner(
            onDetect: (result) {
              final code = result.barcodes.first.rawValue;
              if (code != null && code.length >= 8) {
                // Extraer código de 8 caracteres alfanuméricos
                final match = RegExp(r'[A-Z0-9]{8}').firstMatch(code.toUpperCase());
                if (match != null) {
                  Navigator.pop(context, match.group(0));
                }
              }
            },
          ),
          // Overlay de escaneo
          Center(
            child: Container(
              width: 250,
              height: 250,
              decoration: BoxDecoration(
                border: Border.all(color: AppColors.primary, width: 3),
                borderRadius: BorderRadius.circular(16),
              ),
            ),
          ),
          // Mensaje de error
          if (_error != null)
            Positioned(
              bottom: 40,
              left: 20,
              right: 20,
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.error.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  _error!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: AppColors.error),
                ),
              ),
            ),
          // Instrucción
          Positioned(
            bottom: 100,
            left: 20,
            right: 20,
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.surface.withValues(alpha: 0.8),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Text(
                'Apunta la cámara al código QR del servidor',
                textAlign: TextAlign.center,
                style: TextStyle(color: AppColors.textSecondary, fontSize: 14),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════
//  SESSION SCREEN
// ═══════════════════════════════════════════════════════════

class SessionScreen extends StatefulWidget {
  final WebSocketChannel wsChannel;
  final ServerInfo server;
  final String roomCode;

  const SessionScreen({
    super.key,
    required this.wsChannel,
    required this.server,
    required this.roomCode,
  });

  @override
  State<SessionScreen> createState() => _SessionScreenState();
}

class _SessionScreenState extends State<SessionScreen>
    with SingleTickerProviderStateMixin {
  late String _currentRoomCode;
  final List<Map<String, dynamic>> _messages = [];
  final List<Map<String, dynamic>> _clipboardHistory = [];
  final List<Map<String, dynamic>> _fileHistory = [];
  bool _isWsConnected = false;
  StreamSubscription? _wsSub;

  late AnimationController _entryCtrl;
  late Animation<double> _chatFade;
  late Animation<Offset> _chatSlide;
  late Animation<double> _btnFade;
  late Animation<Offset> _btnSlide;
  late Animation<double> _appBarFade;

  @override
  void initState() {
    super.initState();
    _currentRoomCode = widget.roomCode;

    // Animación de entrada: chat aparece primero, luego botón
    _entryCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 1200));

    _chatFade = Tween<double>(begin: 0, end: 1).animate(
      CurvedAnimation(parent: _entryCtrl, curve: const Interval(0.0, 0.5, curve: Curves.easeOut)),
    );
    _chatSlide = Tween<Offset>(
      begin: const Offset(0, 0.15),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _entryCtrl, curve: const Interval(0.0, 0.5, curve: Curves.easeOut)));

    _appBarFade = Tween<double>(begin: 0, end: 1).animate(
      CurvedAnimation(parent: _entryCtrl, curve: const Interval(0.0, 0.4, curve: Curves.easeOut)),
    );

    _btnFade = Tween<double>(begin: 0, end: 1).animate(
      CurvedAnimation(parent: _entryCtrl, curve: const Interval(0.4, 0.8, curve: Curves.easeOutBack)),
    );
    _btnSlide = Tween<Offset>(
      begin: const Offset(0, 0.3),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _entryCtrl, curve: const Interval(0.4, 0.8, curve: Curves.easeOutBack)));

    _loadHistory();
    _initWs();
    _entryCtrl.forward();
  }

  void _initWs() {
    try {
      _wsSub = widget.wsChannel.stream.listen(
        _onMessage,
        onDone: () => setState(() => _isWsConnected = false),
        onError: (_) => setState(() => _isWsConnected = false),
      );
      setState(() => _isWsConnected = true);
    } catch (e) {
      debugPrint('Error inicializando WebSocket: $e');
      setState(() => _isWsConnected = false);
    }
  }

  void _loadHistory() {
    final clip = StorageService().loadClipboardHistory(_currentRoomCode);
    final files = StorageService().loadFileHistory(_currentRoomCode);
    setState(() {
      _clipboardHistory.addAll(clip);
      _fileHistory.addAll(files);
    });
  }

  Future<void> _saveHistory() async {
    await StorageService().saveHistory(_currentRoomCode, _clipboardHistory, _fileHistory);
  }

  void _onMessage(dynamic raw) {
    try {
      final msg = jsonDecode(raw) as Map<String, dynamic>;
      final type = msg['type'];
      final from = msg['from']?.toString() ?? 'dispositivo';
      final myOS = Platform.operatingSystem;

      setState(() {
        if (type == 'clipboard') {
          _clipboardHistory.add(msg);
          Clipboard.setData(ClipboardData(text: msg['content'] ?? ''));
          if (from != myOS) {
            NotificationService().show(
              title: 'Portapapeles recibido',
              body: 'Desde $from: ${msg['content']?.toString().substring(0, (msg['content']?.toString().length ?? 0) > 40 ? 40 : msg['content']?.toString().length)}...',
            );
          }
          _showToast('📋 Portapapeles recibido de $from');
        } else if (type == 'file_uploaded') {
          _fileHistory.add(msg);
          if (from != myOS) {
            NotificationService().show(
              title: 'Archivo recibido',
              body: msg['filename'] ?? 'archivo',
            );
          }
          _showToast('📁 Archivo recibido: ${msg['filename']}');
        } else if (type == 'code_changed') {
          setState(() {
            _currentRoomCode = msg['newCode'] ?? _currentRoomCode;
          });
          _showToast('🔄 Código actualizado: ${msg['newCode']}');
        } else if (type == 'system') {
          _showToast(msg['message'] ?? '');
        }
        _messages.add(msg);
      });
      _saveHistory();
    } catch (_) {}
  }

  void _showToast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(text, style: const TextStyle(color: AppColors.textPrimary)),
        backgroundColor: AppColors.surfaceLight,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  void _sendFileEvent(Map<String, dynamic> fileData) {
    widget.wsChannel.sink.add(jsonEncode({'type': 'file_uploaded', ...fileData}));
  }

  @override
  void dispose() {
    _wsSub?.cancel();
    _entryCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: PreferredSize(
        preferredSize: const Size.fromHeight(60),
        child: FadeTransition(
          opacity: _appBarFade,
          child: AppBar(
            title: Column(
              children: [
                const Text('SyncBridge'),
                Text(
                  'Sala $_currentRoomCode',
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.textMuted,
                    fontWeight: FontWeight.normal,
                  ),
                ),
              ],
            ),
            leading: IconButton(
              icon: const Icon(Icons.arrow_back_ios_new, color: AppColors.textSecondary),
              onPressed: () {
                widget.wsChannel.sink.close();
                Navigator.pushReplacement(
                  context,
                  FadePageRoute(builder: (_) => const WelcomeScreen()),
                );
              },
            ),
            actions: [
              IconButton(
                icon: const Icon(Icons.qr_code, color: AppColors.textSecondary),
                tooltip: 'Compartir QR',
                onPressed: () {
                  showDialog(
                    context: context,
                    builder: (_) => QRShareDialog(code: _currentRoomCode),
                  );
                },
              ),
              IconButton(
                icon: const Icon(Icons.delete_outline, color: AppColors.error),
                tooltip: 'Borrar historial',
                onPressed: () async {
                  final confirm = await showDialog<bool>(
                    context: context,
                    builder: (_) => AlertDialog(
                      backgroundColor: AppColors.surface,
                      title: const Text('Borrar historial', style: TextStyle(color: AppColors.textPrimary)),
                      content: const Text('¿Eliminar todo el historial de esta sala?', style: TextStyle(color: AppColors.textSecondary)),
                      actions: [
                        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancelar')),
                        TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Borrar', style: TextStyle(color: AppColors.error))),
                      ],
                    ),
                  );
                  if (confirm == true) {
                    await StorageService().clearHistory(_currentRoomCode);
                    setState(() {
                      _clipboardHistory.clear();
                      _fileHistory.clear();
                      _messages.clear();
                    });
                    _showToast('Historial borrado');
                  }
                },
              ),
              const SizedBox(width: 4),
              AnimatedContainer(
                duration: _kDur,
                margin: const EdgeInsets.only(right: 16),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: _isWsConnected
                      ? AppColors.success.withValues(alpha: 0.15)
                      : AppColors.error.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 300),
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: _isWsConnected ? AppColors.success : AppColors.error,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      _isWsConnected ? 'Conectado' : 'Desconectado',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: _isWsConnected ? AppColors.success : AppColors.error,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      body: Column(
        children: [
          // Chat area
          Expanded(
            child: FadeTransition(
              opacity: _chatFade,
              child: SlideTransition(
                position: _chatSlide,
                child: _buildChatView(),
              ),
            ),
          ),
          // Clipboard button
          FadeTransition(
            opacity: _btnFade,
            child: SlideTransition(
              position: _btnSlide,
              child: _buildClipboardButton(),
            ),
          ),
        ],
      ),
    );
  }

  // ---------- CHAT VIEW ----------

  final _chatController = TextEditingController();

  void _sendChat() {
    final text = _chatController.text.trim();
    if (text.isEmpty) return;
    widget.wsChannel.sink.add(jsonEncode({
      'type': 'text',
      'message': text,
      'from': Platform.operatingSystem,
    }));
    _chatController.clear();
    setState(() {});
  }

  Widget _buildChatView() {
    final chatMessages = _messages.where((m) {
      final t = m['type'];
      return t == 'broadcast' || t == 'system' || t == 'clipboard' || t == 'file_uploaded';
    }).toList();

    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface.withValues(alpha: 0.3),
        borderRadius: const BorderRadius.only(
          bottomLeft: Radius.circular(20),
          bottomRight: Radius.circular(20),
        ),
      ),
      child: Column(
        children: [
          Expanded(
            child: chatMessages.isEmpty
                ? Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.chat_bubble_outline, size: 48, color: AppColors.textMuted.withValues(alpha: 0.4)),
                        const SizedBox(height: 16),
                        Text(
                          'Sesión activa',
                          style: TextStyle(fontSize: 16, color: AppColors.textMuted.withValues(alpha: 0.7)),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Los mensajes y archivos aparecerán aquí',
                          style: TextStyle(fontSize: 13, color: AppColors.textMuted.withValues(alpha: 0.5)),
                        ),
                      ],
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.all(16),
                    itemCount: chatMessages.length,
                    itemBuilder: (context, index) {
                      final msg = chatMessages[index];
                      return _buildChatMessage(msg);
                    },
                  ),
          ),
          // Chat input
          Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _chatController,
                    style: const TextStyle(color: AppColors.textPrimary, fontSize: 14),
                    decoration: const InputDecoration(
                      hintText: 'Mensaje...',
                      contentPadding: EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      isDense: true,
                    ),
                    onSubmitted: (_) => _sendChat(),
                  ),
                ),
                const SizedBox(width: 8),
                AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  decoration: BoxDecoration(
                    color: _chatController.text.isNotEmpty ? AppColors.primary : AppColors.surfaceLight,
                    shape: BoxShape.circle,
                  ),
                  child: IconButton(
                    icon: Icon(
                      Icons.send,
                      color: _chatController.text.isNotEmpty ? Colors.white : AppColors.textMuted,
                    ),
                    onPressed: _sendChat,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildChatMessage(Map<String, dynamic> msg) {
    final type = msg['type'];
    final from = msg['from'] ?? 'sistema';

    if (type == 'clipboard') {
      return _buildClipboardBubble(msg, from);
    }
    if (type == 'file_uploaded') {
      return _buildFileBubble(msg, from);
    }
    if (type == 'system') {
      return Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: Text(
          msg['message'] ?? '',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 12,
            color: AppColors.textMuted.withValues(alpha: 0.6),
            fontStyle: FontStyle.italic,
          ),
        ),
      );
    }

    // Regular chat message
    final isMe = from == Platform.operatingSystem;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        constraints: const BoxConstraints(maxWidth: 280),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: isMe ? AppColors.primary.withValues(alpha: 0.2) : AppColors.surfaceLight,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              msg['message'] ?? '',
              style: const TextStyle(fontSize: 14, color: AppColors.textPrimary),
            ),
            const SizedBox(height: 4),
            Text(
              _formatTime(msg['timestamp']),
              style: TextStyle(fontSize: 10, color: AppColors.textMuted.withValues(alpha: 0.5)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildClipboardBubble(Map<String, dynamic> msg, String from) {
    final content = msg['content']?.toString() ?? '';
    final isMe = from == Platform.operatingSystem;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
      child: InkWell(
        onTap: () {
          Clipboard.setData(ClipboardData(text: content));
          _showToast('📋 Copiado al portapapeles');
        },
        borderRadius: BorderRadius.circular(14),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 300),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: AppColors.accent.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppColors.accent.withValues(alpha: 0.2)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.content_paste, size: 14, color: AppColors.accent),
                  const SizedBox(width: 6),
                  Text(
                    'Portapapeles de $from',
                    style: const TextStyle(fontSize: 11, color: AppColors.accent, fontWeight: FontWeight.w600),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                content,
                style: const TextStyle(fontSize: 13, color: AppColors.textPrimary),
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFileBubble(Map<String, dynamic> msg, String from) {
    final filename = msg['filename']?.toString() ?? 'archivo';
    final size = msg['size'] ?? 0;
    final isMe = from == Platform.operatingSystem;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppColors.primary.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.primary.withValues(alpha: 0.2)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: AppColors.primary.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Icon(Icons.insert_drive_file, color: AppColors.primaryLight, size: 18),
            ),
            const SizedBox(width: 10),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  filename,
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
                ),
                Text(
                  '${_formatBytes(size)} • ${_formatTime(msg['timestamp'])}',
                  style: const TextStyle(fontSize: 11, color: AppColors.textMuted),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  // ---------- CLIPBOARD BUTTON ----------

  Widget _buildClipboardButton() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      child: AnimatedBuilder(
        animation: _entryCtrl,
        builder: (_, __) {
          return Material(
            color: AppColors.primary,
            borderRadius: BorderRadius.circular(14),
            elevation: _entryCtrl.value * 8,
            child: InkWell(
              onTap: _pasteFromClipboard,
              borderRadius: BorderRadius.circular(14),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.content_paste_go,
                      color: Colors.white,
                      size: 20 + (_entryCtrl.value * 4),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      'Pegar portapapeles',
                      style: TextStyle(
                        fontSize: 15 + (_entryCtrl.value * 1),
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                        letterSpacing: 0.5,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text;
    if (text == null || text.isEmpty) {
      _showToast('Portapapeles vacío');
      return;
    }
    await Clipboard.setData(ClipboardData(text: text));
    _showToast('📋 "${text.substring(0, text.length > 30 ? 30 : text.length)}..." pegado');
  }

  // ---------- HELPERS ----------

  String _formatTime(dynamic ts) {
    if (ts == null) return '';
    try {
      final dt = DateTime.parse(ts.toString()).toLocal();
      return '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
    } catch (_) {
      return '';
    }
  }

  String _formatBytes(dynamic bytes) {
    final b = bytes is int ? bytes : int.tryParse(bytes.toString()) ?? 0;
    if (b < 1024) return '$b B';
    if (b < 1024 * 1024) return '${(b / 1024).toStringAsFixed(1)} KB';
    return '${(b / (1024 * 1024)).toStringAsFixed(2)} MB';
  }
}

// ═══════════════════════════════════════════════════════════
//  DIALOG DE UPLOAD
// ═══════════════════════════════════════════════════════════

class _UploadDialog extends StatefulWidget {
  final PlatformFile file;
  final ServerInfo server;
  final void Function(Map<String, dynamic>) onSuccess;
  final void Function(String) onError;

  const _UploadDialog({
    required this.file,
    required this.server,
    required this.onSuccess,
    required this.onError,
  });

  @override
  State<_UploadDialog> createState() => _UploadDialogState();
}

class _UploadDialogState extends State<_UploadDialog>
    with SingleTickerProviderStateMixin {
  double _progress = 0;
  String _status = 'Preparando...';
  late AnimationController _iconAnim;

  @override
  void initState() {
    super.initState();
    _iconAnim = AnimationController(vsync: this, duration: const Duration(seconds: 2))..repeat();
    _doUpload();
  }

  @override
  void dispose() {
    _iconAnim.dispose();
    super.dispose();
  }

  Future<void> _doUpload() async {
    try {
      setState(() => _status = 'Conectando...');
      final uri = Uri.parse(
        'http://${widget.server.host}:${widget.server.port}/api/upload',
      );
      final request = http.MultipartRequest('POST', uri);

      if (widget.file.readStream != null) {
        final stream = widget.file.readStream!;
        final total = widget.file.size;
        int sent = 0;
        final trackedStream = stream.map((chunk) {
          sent += chunk.length;
          if (mounted) {
            setState(() {
              _progress = sent / total;
              _status = 'Subiendo... ${(sent / 1024).toStringAsFixed(0)} KB';
            });
          }
          return chunk;
        });
        request.files.add(
          http.MultipartFile('file', trackedStream, total, filename: widget.file.name),
        );
      } else if (widget.file.bytes != null) {
        request.files.add(
          http.MultipartFile.fromBytes('file', widget.file.bytes!, filename: widget.file.name),
        );
      } else {
        throw Exception('No se pudo leer el archivo');
      }

      final streamedResponse = await request.send();
      final response = await http.Response.fromStream(streamedResponse);

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        widget.onSuccess(data);
      } else {
        widget.onError('HTTP ${response.statusCode}: ${response.body}');
      }
    } catch (e) {
      widget.onError(e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          RotationTransition(
            turns: _iconAnim,
            child: const Icon(Icons.cloud_sync, size: 44, color: AppColors.primaryLight),
          ),
          const SizedBox(height: 20),
          Text(
            widget.file.name,
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: AppColors.textPrimary,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 24),
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: TweenAnimationBuilder<double>(
              duration: const Duration(milliseconds: 300),
              curve: _kCurve,
              tween: Tween<double>(begin: 0, end: _progress),
              builder: (_, value, __) {
                return LinearProgressIndicator(
                  value: value,
                  backgroundColor: AppColors.surfaceLight,
                  valueColor: const AlwaysStoppedAnimation(AppColors.primary),
                  minHeight: 8,
                );
              },
            ),
          ),
          const SizedBox(height: 14),
          Text(_status, style: const TextStyle(fontSize: 13, color: AppColors.textSecondary)),
        ],
      ),
    );
  }
}
