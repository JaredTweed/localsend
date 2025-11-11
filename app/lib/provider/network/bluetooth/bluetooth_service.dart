import 'dart:async';
import 'package:common/model/device.dart';
import 'package:flutter/foundation.dart';
import 'package:localsend_app/provider/network/bluetooth/bluetooth_plugin.dart';
import 'package:localsend_app/provider/network/nearby_devices_provider.dart';
import 'package:localsend_app/util/native/platform_check.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:refena_flutter/refena_flutter.dart';

class BluetoothState {
  final bool available;
  final bool scanning;

  const BluetoothState({
    required this.available,
    required this.scanning,
  });

  const BluetoothState.initial() : available = false, scanning = false;

  BluetoothState copyWith({
    bool? available,
    bool? scanning,
  }) {
    return BluetoothState(
      available: available ?? this.available,
      scanning: scanning ?? this.scanning,
    );
  }
}

final bluetoothServiceProvider = NotifierProvider<BluetoothService, BluetoothState>((ref) {
  return BluetoothService();
});

class BluetoothService extends Notifier<BluetoothState> {
  StreamSubscription<BluetoothScanEvent>? _scanSubscription;
  StreamSubscription<BluetoothTransportEvent>? _transportSubscription;
  final Map<BluetoothConnectionId, _BluetoothSocketHandle> _sockets = {};
  final Map<BluetoothConnectionId, Completer<BluetoothSocket>> _pendingConnections = {};
  final StreamController<BluetoothSocket> _incomingConnections = StreamController.broadcast();
  bool _serverRunning = false;

  @override
  BluetoothState init() => const BluetoothState.initial();

  Stream<BluetoothSocket> get incomingConnections => _incomingConnections.stream;

  BluetoothSocket? getSocket(BluetoothConnectionId id) => _sockets[id]?.socket;

  Future<BluetoothSocket> connect(Device device) async {
    if (!checkPlatform([TargetPlatform.android])) {
      throw StateError('Bluetooth transfers are only supported on Android for now.');
    }

    await _ensureTransportSubscription();

    final address = device.deviceModel ?? device.fingerprint;
    if (address.trim().isEmpty) {
      throw StateError('Device does not expose a Bluetooth address.');
    }

    final id = await BluetoothPlugin.connect(address);
    _createSocket(
      id: id,
      address: address,
      name: device.alias,
      incoming: false,
    );
    final completer = Completer<BluetoothSocket>();
    _pendingConnections[id] = completer;
    return completer.future;
  }

  Future<void> startScan() async {
    if (!checkPlatform([TargetPlatform.android])) {
      // Bluetooth transfers are only supported on Android for now.
      return;
    }

    if (!state.available) {
      final supported = await BluetoothPlugin.isSupported();
      state = state.copyWith(available: supported);
      if (!supported) {
        return;
      }
    }

    final permissionsGranted = await _requestPermissions();
    if (!permissionsGranted) {
      return;
    }

    _scanSubscription ??= BluetoothPlugin.scanEvents().listen(_handleScanEvent);
    await _ensureTransportSubscription();

    await BluetoothPlugin.startScan();
    state = state.copyWith(scanning: true);
  }

  Future<void> stopScan() async {
    await BluetoothPlugin.stopScan();
    await _scanSubscription?.cancel();
    _scanSubscription = null;
    state = state.copyWith(scanning: false);
  }

  Future<void> startServer() async {
    if (!checkPlatform([TargetPlatform.android])) {
      return;
    }
    await _ensureTransportSubscription();
    if (_serverRunning) {
      return;
    }
    await BluetoothPlugin.startServer();
    _serverRunning = true;
  }

  Future<void> stopServer() async {
    if (!_serverRunning) {
      return;
    }
    await BluetoothPlugin.stopServer();
    _serverRunning = false;
  }

  void _handleScanEvent(BluetoothScanEvent event) {
    switch (event.type) {
      case BluetoothScanEventType.found:
        final device = _convertEventToDevice(event);
        ref.redux(nearbyDevicesProvider).dispatchAsync(RegisterBluetoothDeviceAction(device)); // ignore: discarded_futures
        break;
      case BluetoothScanEventType.lost:
        ref.redux(nearbyDevicesProvider).dispatch(UnregisterBluetoothDeviceAction(event.id));
        break;
    }
  }

  void _handleTransportEvent(BluetoothTransportEvent event) {
    switch (event.type) {
      case BluetoothTransportEventType.incoming:
        final handle = _createSocket(
          id: event.connectionId,
          address: event.address,
          name: event.name,
          incoming: true,
        );
        handle.markReady();
        _incomingConnections.add(handle.socket);
        break;
      case BluetoothTransportEventType.connected:
        final handle = _createSocket(
          id: event.connectionId,
          address: event.address,
          name: event.name,
          incoming: false,
        );
        handle.markReady();
        _pendingConnections.remove(event.connectionId)?.complete(handle.socket);
        break;
      case BluetoothTransportEventType.data:
        final data = event.data;
        if (data != null) {
          _sockets[event.connectionId]?.push(data);
        }
        break;
      case BluetoothTransportEventType.disconnected:
        _closeRemote(event.connectionId, null);
        break;
      case BluetoothTransportEventType.error:
        final error = Exception(event.error ?? 'Bluetooth connection error');
        _closeRemote(event.connectionId, error);
        _pendingConnections.remove(event.connectionId)?.completeError(error);
        break;
    }
  }

  Device _convertEventToDevice(BluetoothScanEvent event) {
    return Device(
      signalingId: null,
      ip: null,
      version: 'bluetooth',
      port: -1,
      https: false,
      fingerprint: event.id,
      alias: event.name?.trim().isNotEmpty == true ? event.name!.trim() : (event.address ?? 'Bluetooth Device'),
      deviceModel: event.address,
      deviceType: _mapDeviceType(event),
      download: false,
      discoveryMethods: {BluetoothDiscovery()},
    );
  }

  DeviceType _mapDeviceType(BluetoothScanEvent event) {
    switch (event.deviceClass) {
      case 0x100: // computer major class
      case 0x104:
        return DeviceType.desktop;
      case 0x200: // phone major class
      case 0x204:
        return DeviceType.mobile;
      default:
        return DeviceType.mobile;
    }
  }

  Future<bool> _requestPermissions() async {
    final permissions = <Permission>[
      Permission.bluetooth,
      Permission.bluetoothScan,
      Permission.bluetoothConnect,
    ];

    final results = await permissions.request();
    return results.values.every((status) => status.isGranted);
  }

  Future<void> _ensureTransportSubscription() async {
    _transportSubscription ??= BluetoothPlugin.transportEvents().listen(_handleTransportEvent);
  }

  _BluetoothSocketHandle _createSocket({
    required BluetoothConnectionId id,
    required String? address,
    required String? name,
    required bool incoming,
  }) {
    final existing = _sockets[id];
    if (existing != null) {
      existing.updateMeta(address, name);
      return existing;
    }

    final handle = _BluetoothSocketHandle(
      id: id,
      incoming: incoming,
      address: address,
      name: name,
      onWrite: (data) async => BluetoothPlugin.write(id, data),
      onLocalClose: () async {
        await BluetoothPlugin.disconnect(id);
        _closeRemote(id, null);
      },
    );
    _sockets[id] = handle;
    return handle;
  }

  void _closeRemote(BluetoothConnectionId id, Object? error) {
    final handle = _sockets.remove(id);
    handle?.close(error);
    _pendingConnections.remove(id)?.completeError(error ?? StateError('Bluetooth connection closed'));
  }

  @override
  void dispose() {
    unawaited(stopServer());
    unawaited(_scanSubscription?.cancel());
    unawaited(_transportSubscription?.cancel());
    for (final handle in _sockets.values.toList()) {
      handle.close(null);
    }
    _sockets.clear();
    _pendingConnections.clear();
    unawaited(_incomingConnections.close());
    super.dispose();
  }
}

class BluetoothSocket {
  BluetoothSocket._({
    required this.id,
    required this.incoming,
    required Stream<Uint8List> stream,
    required Future<void> Function(Uint8List data) onWrite,
    required Future<void> Function() onClose,
    required this.address,
    required this.name,
    required Future<void> readyFuture,
  }) : _stream = stream,
       _write = onWrite,
       _close = onClose,
       ready = readyFuture;

  final BluetoothConnectionId id;
  final bool incoming;
  final Stream<Uint8List> _stream;
  final Future<void> Function(Uint8List data) _write;
  final Future<void> Function() _close;
  String? address;
  String? name;
  final Future<void> ready;

  Stream<Uint8List> get bytes => _stream;

  Future<void> write(Uint8List bytes) => _write(bytes);

  Future<void> close() => _close();
}

class _BluetoothSocketHandle {
  _BluetoothSocketHandle({
    required BluetoothConnectionId id,
    required bool incoming,
    required String? address,
    required String? name,
    required Future<void> Function(Uint8List data) onWrite,
    required Future<void> Function() onLocalClose,
  }) : _controller = StreamController<Uint8List>.broadcast(),
       _readyCompleter = Completer<void>() {
    socket = BluetoothSocket._(
      id: id,
      incoming: incoming,
      stream: _controller.stream,
      onWrite: onWrite,
      onClose: onLocalClose,
      address: address,
      name: name,
      readyFuture: _readyCompleter.future,
    );
  }

  final StreamController<Uint8List> _controller;
  final Completer<void> _readyCompleter;
  late final BluetoothSocket socket;

  void markReady() {
    if (!_readyCompleter.isCompleted) {
      _readyCompleter.complete();
    }
  }

  void push(Uint8List data) {
    if (!_controller.isClosed) {
      _controller.add(data);
    }
  }

  void updateMeta(String? address, String? name) {
    socket.address = address ?? socket.address;
    socket.name = name ?? socket.name;
  }

  void close(Object? error) {
    if (error != null && !_controller.isClosed) {
      _controller.addError(error);
    }
    if (!_controller.isClosed) {
      unawaited(_controller.close());
    }
    if (!_readyCompleter.isCompleted) {
      if (error != null) {
        _readyCompleter.completeError(error);
      } else {
        _readyCompleter.complete();
      }
    }
  }
}
