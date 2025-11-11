import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:localsend_app/provider/network/bluetooth/bluetooth_service.dart';

enum BluetoothPacketType {
  handshakeRequest(1),
  handshakeResponse(2),
  fileHeader(3),
  fileChunk(4),
  fileComplete(5),
  error(6),
  cancel(7);

  final int id;

  const BluetoothPacketType(this.id);

  static BluetoothPacketType fromId(int id) {
    return BluetoothPacketType.values.firstWhere((type) => type.id == id, orElse: () => throw StateError('Unknown packet type: $id'));
  }
}

class BluetoothPacket {
  final BluetoothPacketType type;
  final Uint8List payload;

  const BluetoothPacket({
    required this.type,
    required this.payload,
  });

  Map<String, dynamic> decodeJson() {
    return jsonDecode(utf8.decode(payload)) as Map<String, dynamic>;
  }
}

class BluetoothPacketStream {
  BluetoothPacketStream(BluetoothSocket socket) {
    _subscription = socket.bytes.listen(
      _onData,
      onError: _controller.addError,
      onDone: _controller.close,
    );
  }

  final _controller = StreamController<BluetoothPacket>.broadcast();
  final List<int> _buffer = [];
  int _offset = 0;
  StreamSubscription<Uint8List>? _subscription;

  Stream<BluetoothPacket> get stream => _controller.stream;

  void _onData(Uint8List chunk) {
    _buffer.addAll(chunk);
    _drain();
  }

  void _drain() {
    while (_buffer.length - _offset >= 5) {
      final typeId = _buffer[_offset];
      final length = (_buffer[_offset + 1] << 24) | (_buffer[_offset + 2] << 16) | (_buffer[_offset + 3] << 8) | _buffer[_offset + 4];
      if (_buffer.length - _offset - 5 < length) {
        break;
      }
      final payload = Uint8List.fromList(_buffer.sublist(_offset + 5, _offset + 5 + length));
      _offset += 5 + length;
      _controller.add(BluetoothPacket(type: BluetoothPacketType.fromId(typeId), payload: payload));
    }

    if (_offset > 0) {
      if (_offset == _buffer.length) {
        _buffer.clear();
        _offset = 0;
      } else if (_offset >= 4096) {
        _buffer.removeRange(0, _offset);
        _offset = 0;
      }
    }
  }

  Future<void> dispose() async {
    await _subscription?.cancel();
    await _controller.close();
  }
}

Future<void> sendPacket(BluetoothSocket socket, BluetoothPacketType type, List<int> payload) async {
  final lengthBytes = ByteData(4)..setUint32(0, payload.length, Endian.big);
  final header = Uint8List(5);
  header[0] = type.id;
  header.setAll(1, lengthBytes.buffer.asUint8List());
  final data = Uint8List(header.length + payload.length);
  data.setAll(0, header);
  data.setAll(header.length, payload);
  await socket.write(data);
}

Future<void> sendJsonPacket(BluetoothSocket socket, BluetoothPacketType type, Map<String, dynamic> json) {
  return sendPacket(socket, type, utf8.encode(jsonEncode(json)));
}
