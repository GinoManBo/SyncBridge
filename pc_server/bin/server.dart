import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as io;
import 'package:shelf_multipart/shelf_multipart.dart';
import 'package:shelf_web_socket/shelf_web_socket.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

// ---------- Configuración ----------

final _discoveryMulticastAddress = InternetAddress('224.0.0.251');
const _discoveryPort = 4545;
const _discoveryInterval = Duration(seconds: 3);
const _codeLength = 8;
const _codeChars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'; // sin I,O,0,1
const _codeRotationSeconds = 20;

// ---------- Main ----------

void main(List<String> args) async {
  final port = _parsePort(args);
  final serverName = 'pc-server-${Platform.localHostname}';
  var roomCode = _generateCode();

  final uploadDir = _resolveUploadDir();
  Directory(uploadDir).createSync(recursive: true);

  // Salas: código -> conjunto de clientes WS
  final rooms = <String, Set<WebSocketChannel>>{};
  // Mapeo inverso: cliente WS -> código de sala
  final clientRooms = <WebSocketChannel, String>{};

  print('🔑 Código de sala: $roomCode (rota cada ${_codeRotationSeconds}s)');

  // Timer para rotar código cada 20 segundos
  Timer.periodic(const Duration(seconds: _codeRotationSeconds), (_) {
    final oldCode = roomCode;
    roomCode = _generateCode();

    print('');
    print('🔄 Código rotado: $oldCode → $roomCode');

    // Migrar clientes de la sala vieja a la nueva
    final oldClients = rooms.remove(oldCode) ?? <WebSocketChannel>{};
    if (oldClients.isNotEmpty) {
      rooms[roomCode] = oldClients;
      for (final ws in oldClients) {
        clientRooms[ws] = roomCode;
        ws.sink.add(jsonEncode({
          'type': 'code_changed',
          'oldCode': oldCode,
          'newCode': roomCode,
          'message': 'El código de sala ha cambiado. Usa el nuevo código para nuevas conexiones.',
        }));
      }
      print('   ↳ ${oldClients.length} dispositivo(s) migrados a la nueva sala');
    }

    // Actualizar banner
    print('🔑 Nuevo código: $roomCode');
    print('');
  });

  // Handler WebSocket mejorado con salas
  final wsHandler = webSocketHandler((WebSocketChannel ws) {
    print('🟢 Cliente WebSocket conectado');

    ws.stream.listen(
      (rawMessage) {
        try {
          final msg = jsonDecode(rawMessage) as Map<String, dynamic>;
          final type = msg['type'] as String?;

          // Unirse a sala
          if (type == 'join') {
            final code = (msg['code'] as String?)?.toUpperCase().trim();
            if (code == null || code.length != _codeLength) {
              ws.sink.add(jsonEncode({
                'type': 'error',
                'message': 'Código inválido. Debe tener $_codeLength caracteres.',
              }));
              return;
            }

            // Salir de sala previa si existe
            final prevCode = clientRooms[ws];
            if (prevCode != null) {
              rooms[prevCode]?.remove(ws);
              if (rooms[prevCode]?.isEmpty ?? false) rooms.remove(prevCode);
            }

            rooms.putIfAbsent(code, () => <WebSocketChannel>{}).add(ws);
            clientRooms[ws] = code;

            ws.sink.add(jsonEncode({
              'type': 'joined',
              'code': code,
              'clients': rooms[code]?.length ?? 1,
            }));

            // Notificar a otros de la sala
            _broadcastToRoom(rooms, code, ws, {
              'type': 'system',
              'message': 'Un nuevo dispositivo se unió a la sala',
              'timestamp': DateTime.now().toIso8601String(),
              'clients': rooms[code]?.length ?? 1,
            });

            print('📎 Cliente unido a sala [$code] (${rooms[code]?.length} dispositivos)');
            return;
          }

          // Retransmitir mensaje a la sala
          final code = clientRooms[ws];
          if (code == null) {
            ws.sink.add(jsonEncode({
              'type': 'error',
              'message': 'No estás en ninguna sala. Envía primero un mensaje type: join',
            }));
            return;
          }

          // Mensajes especiales con procesamiento
          if (type == 'clipboard') {
            _broadcastToRoom(rooms, code, ws, {
              'type': 'clipboard',
              'content': msg['content'] ?? '',
              'from': msg['from'] ?? 'dispositivo',
              'timestamp': DateTime.now().toIso8601String(),
            });
            print('📋 Portapapeles recibido en sala [$code]');
            return;
          }

          if (type == 'file_uploaded') {
            _broadcastToRoom(rooms, code, ws, {
              'type': 'file_uploaded',
              'filename': msg['filename'] ?? '',
              'size': msg['size'] ?? 0,
              'path': msg['path'] ?? '',
              'timestamp': DateTime.now().toIso8601String(),
            });
            print('📁 Archivo compartido en sala [$code]: ${msg['filename']}');
            return;
          }

          // Mensaje genérico (chat)
          _broadcastToRoom(rooms, code, ws, {
            'type': 'broadcast',
            'from': msg['from'] ?? 'anónimo',
            'message': msg['message'] ?? rawMessage,
            'timestamp': DateTime.now().toIso8601String(),
            'clients': rooms[code]?.length ?? 1,
          });
        } catch (e) {
          print('⚠️ Error procesando mensaje WS: $e');
        }
      },
      onDone: () {
        print('🔴 Cliente WebSocket desconectado');
        final code = clientRooms[ws];
        if (code != null) {
          rooms[code]?.remove(ws);
          if (rooms[code]?.isEmpty ?? false) rooms.remove(code);
          _broadcastToRoom(rooms, code, null, {
            'type': 'system',
            'message': 'Un dispositivo salió de la sala',
            'timestamp': DateTime.now().toIso8601String(),
            'clients': rooms[code]?.length ?? 0,
          });
        }
        clientRooms.remove(ws);
      },
      onError: (error) {
        print('⚠️ Error en WebSocket: $error');
        final code = clientRooms[ws];
        if (code != null) rooms[code]?.remove(ws);
        clientRooms.remove(ws);
      },
    );

    // Mensaje de bienvenida inmediato con el código del servidor
    ws.sink.add(jsonEncode({
      'type': 'welcome',
      'server': serverName,
      'message': 'Conectado al servidor. Usa {type: join, code: "$roomCode"} para entrar a una sala.',
      'roomCode': roomCode,
    }));
  });

  // Handler HTTP principal
  Future<Response> handler(Request request) async {
    final corsHeaders = {
      'Access-Control-Allow-Origin': '*',
      'Access-Control-Allow-Methods': 'GET, POST, OPTIONS',
      'Access-Control-Allow-Headers': 'Content-Type',
    };

    if (request.method == 'OPTIONS') {
      return Response.ok('', headers: corsHeaders);
    }

    final path = request.url.path;

    if (path == 'api/status') {
      return Response.ok(
        jsonEncode({
          'status': 'running',
          'server': serverName,
          'roomCode': roomCode,
          'timestamp': DateTime.now().toIso8601String(),
          'websocketClients': clientRooms.length,
          'activeRooms': rooms.length,
          'platform': Platform.operatingSystem,
        }),
        headers: {'Content-Type': 'application/json', ...corsHeaders},
      );
    }

    if (path == 'api/upload' && request.method == 'POST') {
      return _handleUpload(request, uploadDir, corsHeaders);
    }

    if (path == 'ws') {
      return wsHandler(request);
    }

    return Response.notFound(
      jsonEncode({'error': 'Not found'}),
      headers: {'Content-Type': 'application/json', ...corsHeaders},
    );
  }

  final loggedHandler = logRequests().addHandler(handler);

  // Iniciar servidor HTTP
  final server = await io.serve(loggedHandler, InternetAddress.anyIPv4, port);
  final serverUrl = 'http://${server.address.host}:${server.port}';
  print('');
  print('╔══════════════════════════════════════════════════════╗');
  print('║         PC SERVER - SINCRONIZACIÓN POR CÓDIGO      ║');
  print('╠══════════════════════════════════════════════════════╣');
  print('║  🚀 HTTP:  $serverUrl                    ║');
  print('║  📤 Upload: $serverUrl/api/upload                  ║');
  print('║  🔌 WS:    ws://${server.address.host}:${server.port}/ws                    ║');
  print('║  🔑 CÓDIGO:  $roomCode                             ║');
  print('╚══════════════════════════════════════════════════════╝');
  print('');

  final discoveryTimer = await _startDiscoveryBroadcast(server.address.host, port, serverName, roomCode);

  print('Presiona Ctrl+C para detener...');
  await ProcessSignal.sigint.watch().first;
  print('\n👋 Cerrando servidor...');
  discoveryTimer.cancel();
  await server.close();
  exit(0);
}

// ---------- Helpers de salas ----------

void _broadcastToRoom(
  Map<String, Set<WebSocketChannel>> rooms,
  String code,
  WebSocketChannel? sender,
  Map<String, dynamic> payload,
) {
  final room = rooms[code];
  if (room == null) return;
  final json = jsonEncode(payload);
  for (final client in room) {
    if (client == sender) continue;
    try {
      client.sink.add(json);
    } catch (_) {}
  }
}

// ---------- Upload handler ----------

Future<Response> _handleUpload(
  Request request,
  String uploadDir,
  Map<String, String> corsHeaders,
) async {
  final form = request.formData();
  if (form == null) {
    return Response(400,
      body: jsonEncode({'success': false, 'error': 'Expected multipart/form-data'}),
      headers: {'Content-Type': 'application/json', ...corsHeaders},
    );
  }

  try {
    await for (final data in form.formData) {
      final filename = data.filename;
      if (filename == null || filename.isEmpty) continue;

      final uniqueName = _uniqueFilename(uploadDir, filename);
      final filePath = p.join(uploadDir, uniqueName);
      final file = File(filePath);
      final sink = file.openWrite();

      int totalBytes = 0;
      final stopwatch = Stopwatch()..start();
      print('📤 Iniciando recepción de "$filename"...');

      await for (final chunk in data.part) {
        sink.add(chunk);
        totalBytes += chunk.length;
        print('   ↳ Recibidos $totalBytes bytes...');
      }

      await sink.close();
      stopwatch.stop();

      final size = await file.length();
      print('✅ Archivo guardado: $filePath ($size bytes en ${stopwatch.elapsedMilliseconds}ms)');

      return Response.ok(
        jsonEncode({
          'success': true,
          'filename': uniqueName,
          'size': size,
          'path': filePath,
        }),
        headers: {'Content-Type': 'application/json', ...corsHeaders},
      );
    }

    return Response(400,
      body: jsonEncode({'success': false, 'error': 'No file found in request'}),
      headers: {'Content-Type': 'application/json', ...corsHeaders},
    );
  } catch (e, stack) {
    print('❌ Error en upload: $e\n$stack');
    return Response(500,
      body: jsonEncode({'success': false, 'error': e.toString()}),
      headers: {'Content-Type': 'application/json', ...corsHeaders},
    );
  }
}

// ---------- Utilidades ----------

String _generateCode() {
  final rand = Random.secure();
  return List.generate(_codeLength, (_) => _codeChars[rand.nextInt(_codeChars.length)]).join();
}

String _uniqueFilename(String dir, String filename) {
  final base = p.basenameWithoutExtension(filename);
  final ext = p.extension(filename);
  var candidate = filename;
  var counter = 1;
  while (File(p.join(dir, candidate)).existsSync()) {
    candidate = '$base ($counter)$ext';
    counter++;
  }
  return candidate;
}

String _resolveUploadDir() {
  final env = Platform.environment['UPLOAD_DIR'];
  if (env != null && env.isNotEmpty) return p.absolute(env);
  final downloads = p.join(Platform.environment['HOME'] ?? '', 'Descargas');
  if (Directory(downloads).existsSync()) return p.absolute(downloads);
  return p.absolute(Directory.current.path, 'uploads');
}

int _parsePort(List<String> args) {
  const defaultPort = 8080;
  if (args.isNotEmpty) {
    final parsed = int.tryParse(args.first);
    if (parsed != null) return parsed;
  }
  return defaultPort;
}

Future<Timer> _startDiscoveryBroadcast(String host, int port, String serverName, String roomCode) async {
  String localIp = host;
  if (host == '0.0.0.0') {
    try {
      final interfaces = await NetworkInterface.list(
        includeLinkLocal: false,
        type: InternetAddressType.IPv4,
      );
      for (final interface in interfaces) {
        for (final addr in interface.addresses) {
          if (!addr.isLoopback && addr.type == InternetAddressType.IPv4) {
            localIp = addr.address;
            break;
          }
        }
        if (localIp != '0.0.0.0') break;
      }
    } catch (_) {}
  }

  final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);

  _sendDiscoveryPacket(socket, localIp, port, serverName, roomCode);
  print('📡 Anuncio multicast iniciado en $_discoveryMulticastAddress:$_discoveryPort');

  final timer = Timer.periodic(_discoveryInterval, (_) {
    _sendDiscoveryPacket(socket, localIp, port, serverName, roomCode);
  });

  return timer;
}

void _sendDiscoveryPacket(RawDatagramSocket socket, String ip, int port, String name, String code) {
  final packet = jsonEncode({
    'type': 'dart_server_announce',
    'name': name,
    'host': ip,
    'port': port,
    'roomCode': code,
    'timestamp': DateTime.now().millisecondsSinceEpoch,
  });
  socket.send(utf8.encode(packet), _discoveryMulticastAddress, _discoveryPort);
}
