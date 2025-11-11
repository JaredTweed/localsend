import 'dart:async';
import 'package:flutter/services.dart';

typedef BluetoothConnectionId = String;

class BluetoothPlugin {
  static const MethodChannel _methodChannel = MethodChannel('org.localsend.bluetooth/methods');
  static const EventChannel _scanChannel = EventChannel('org.localsend.bluetooth/scan');
  static const EventChannel _transportChannel = EventChannel('org.localsend.bluetooth/transport');

  static Stream<BluetoothScanEvent> scanEvents() {
    return _scanChannel.receiveBroadcastStream().where((event) => event != null).map((dynamic event) {
      if (event is Map) {
        return BluetoothScanEvent.fromMap(event.cast<String, Object?>());
      }
      throw PlatformException(code: 'invalid_event', message: 'Invalid bluetooth scan event: $event');
    });
  }

  static Stream<BluetoothTransportEvent> transportEvents() {
    return _transportChannel.receiveBroadcastStream().where((event) => event != null).map((dynamic event) {
      if (event is Map) {
        return BluetoothTransportEvent.fromMap(event.cast<String, Object?>());
      }
      throw PlatformException(code: 'invalid_event', message: 'Invalid bluetooth transport event: $event');
    });
  }

  static Future<bool> isSupported() async {
    return await _methodChannel.invokeMethod<bool>('isSupported') ?? false;
  }

  static Future<void> startScan() async {
    await _methodChannel.invokeMethod('startScan');
  }

  static Future<void> stopScan() async {
    await _methodChannel.invokeMethod('stopScan');
  }

  static Future<void> startServer() async {
    await _methodChannel.invokeMethod('startServer');
  }

  static Future<void> stopServer() async {
    await _methodChannel.invokeMethod('stopServer');
  }

  static Future<BluetoothConnectionId> connect(String address) async {
    final result = await _methodChannel.invokeMethod<String>('connect', {'address': address});
    if (result == null) {
      throw PlatformException(code: 'connect_failed', message: 'Bluetooth connect result was null');
    }
    return result;
  }

  static Future<void> disconnect(BluetoothConnectionId id) async {
    await _methodChannel.invokeMethod('disconnect', {'connectionId': id});
  }

  static Future<void> write(BluetoothConnectionId id, Uint8List bytes) async {
    await _methodChannel.invokeMethod('write', {'connectionId': id, 'bytes': bytes});
  }
}

enum BluetoothScanEventType { found, lost }

class BluetoothScanEvent {
  final BluetoothScanEventType type;
  final String id;
  final String? name;
  final String? address;
  final int? deviceClass;
  final int? deviceType;
  final int? rssi;

  BluetoothScanEvent({
    required this.type,
    required this.id,
    required this.name,
    required this.address,
    required this.deviceClass,
    required this.deviceType,
    required this.rssi,
  });

  factory BluetoothScanEvent.fromMap(Map<String, Object?> map) {
    final type = switch (map['event']) {
      'found' => BluetoothScanEventType.found,
      'lost' => BluetoothScanEventType.lost,
      final Object? other => throw PlatformException(code: 'invalid_event', message: 'Unknown scan event type: $other'),
    };

    final id = map['id'] as String?;
    if (id == null) {
      throw PlatformException(code: 'invalid_event', message: 'Bluetooth event missing id: $map');
    }

    return BluetoothScanEvent(
      type: type,
      id: id,
      name: map['name'] as String?,
      address: map['address'] as String?,
      deviceClass: map['deviceClass'] as int?,
      deviceType: map['deviceType'] as int?,
      rssi: map['rssi'] as int?,
    );
  }
}

enum BluetoothTransportEventType {
  incoming,
  connected,
  data,
  disconnected,
  error,
}

class BluetoothTransportEvent {
  final BluetoothTransportEventType type;
  final BluetoothConnectionId connectionId;
  final String? address;
  final String? name;
  final Uint8List? data;
  final String? error;

  BluetoothTransportEvent({
    required this.type,
    required this.connectionId,
    required this.address,
    required this.name,
    required this.data,
    required this.error,
  });

  factory BluetoothTransportEvent.fromMap(Map<String, Object?> map) {
    final type = switch (map['type']) {
      'incoming' => BluetoothTransportEventType.incoming,
      'connected' => BluetoothTransportEventType.connected,
      'data' => BluetoothTransportEventType.data,
      'disconnected' => BluetoothTransportEventType.disconnected,
      'error' => BluetoothTransportEventType.error,
      final Object? other => throw PlatformException(code: 'invalid_transport', message: 'Unknown transport event type: $other'),
    };

    final id = map['connectionId'] as String?;
    if (id == null) {
      throw PlatformException(code: 'invalid_transport', message: 'Missing connection id for transport event: $map');
    }

    return BluetoothTransportEvent(
      type: type,
      connectionId: id,
      address: map['address'] as String?,
      name: map['name'] as String?,
      data: map['bytes'] is Uint8List ? map['bytes'] as Uint8List : null,
      error: map['error'] as String?,
    );
  }
}
