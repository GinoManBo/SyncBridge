# Stack Flutter + Dart Server (Local Network)

Proyecto de demostración que conecta una aplicación Flutter (móvil/desktop) con un servidor HTTP embebido en la PC, usando descubrimiento automático en red local y comunicación en tiempo real vía WebSockets.

## Arquitectura

```
┌─────────────────────┐         UDP Multicast         ┌─────────────────────┐
│   PC (Servidor)     │  ───────────────────────────► │   Móvil (Flutter)   │
│   Dart + Shelf      │     Anuncio: IP + Puerto      │   UDP Listener      │
└─────────────────────┘                               └─────────────────────┘
         │                                                      │
         │              HTTP / WebSocket                        │
         │◄────────────────────────────────────────────────────►│
         │                                                      │
    ┌────┴────┐                                           ┌────┴────┐
    │  shelf  │                                           │  http   │
    │  ws     │                                           │  ws     │
    └─────────┘                                           └─────────┘
```

## Stack Tecnológico

| Capa | Tecnología | Uso |
|------|-----------|-----|
| UI | Flutter | Interfaz multiplataforma (Android, iOS, Linux, Windows, macOS) |
| Lenguaje | Dart | Cliente y servidor |
| Servidor HTTP | `shelf` + `dart:io` | API REST y servidor WebSocket embebido en PC |
| Cliente HTTP | `http` | Peticiones REST desde el móvil |
| Descubrimiento | `dart:io` (UDP Multicast) | Descubrimiento automático de servidores en red local |
| Tiempo real | `shelf_web_socket` + `web_socket_channel` | Chat bidireccional PC ↔ móvil |

> **Nota técnica**: El paquete `multicast_dns` solo soporta **descubrimiento**, no publicación de servicios. Por eso el servidor usa UDP multicast nativo (`dart:io`) para anunciar su presencia, lo cual es funcionalmente equivalente y multiplataforma sin dependencias nativas.

## Estructura

```
.
├── pc_server/          # Servidor Dart
│   ├── bin/server.dart # Entry point
│   └── pubspec.yaml    # Dependencias: shelf, shelf_web_socket
│
└── mobile_app/         # Aplicación Flutter
    ├── lib/main.dart   # UI + descubrimiento + WS
    └── pubspec.yaml    # Dependencias: http, web_socket_channel
```

## Cómo ejecutar

### 1. Servidor (PC)

```bash
cd pc_server
dart pub get
dart run bin/server.dart [puerto]
```

Por defecto usa el puerto `8080`. El servidor:
- Expone `GET /api/status` con información del sistema
- Expone `WS /ws` para comunicación en tiempo real
- Envía broadcasts UDP multicast cada 3 segundos a `224.0.0.251:4545` anunciando su IP y puerto

### 2. Cliente (Móvil / Desktop)

```bash
cd mobile_app
flutter pub get
flutter run
```

En Android, asegúrate de que el móvil esté en la **misma red WiFi** que la PC.

## Funcionalidades

- **Descubrimiento automático**: La app detecta automáticamente servidores en la red sin configurar IPs manualmente
- **Estado del servidor**: Muestra plataforma, clientes conectados y timestamp
- **WebSocket en tiempo real**: Chat bidireccional donde todos los clientes reciben los mensajes instantáneamente
- **Multi-cliente**: El servidor soporta múltiples conexiones WebSocket simultáneas

## Permisos

### Android
El `AndroidManifest.xml` ya incluye:
- `INTERNET`
- `ACCESS_NETWORK_STATE`
- `CHANGE_WIFI_MULTICAST_STATE`

### iOS
Para producción con `nsd` (Bonjour), agrega a `ios/Runner/Info.plist`:
```xml
<key>NSLocalNetworkUsageDescription</key>
<string>Required to discover local network devices</string>
<key>NSBonjourServices</key>
<array>
    <string>_dartserver._tcp</string>
</array>
```

## Alternativas y mejoras futuras

| Escenario | Recomendación |
|-----------|---------------|
| mDNS puro/Bonjour en todas las plataformas | Reemplazar UDP custom por [`bonsoir`](https://pub.dev/packages/bonsoir) |
| Android/iOS nativo | Usar [`nsd`](https://pub.dev/packages/nsd) en el cliente |
| Producción robusta | Agregar autenticación JWT, TLS/wss:, y heartbeat en WebSocket |
| Múltiples salas | Agregar namespaces al WebSocket (`/ws/room-id`) |

## Requisitos

- Dart SDK ≥ 3.7.0
- Flutter ≥ 3.29.0
- Ambos dispositivos en la misma red local (sin firewall bloqueando el puerto del servidor)
