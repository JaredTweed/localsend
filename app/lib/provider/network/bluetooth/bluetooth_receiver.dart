import 'dart:async';
import 'dart:convert';
import 'package:common/model/dto/prepare_upload_request_dto.dart';
import 'package:localsend_app/provider/network/bluetooth/bluetooth_protocol.dart';
import 'package:localsend_app/provider/network/bluetooth/bluetooth_service.dart';
import 'package:localsend_app/provider/network/server/controller/receive_controller.dart';
import 'package:refena_flutter/refena_flutter.dart';

class BluetoothReceiverService {
  BluetoothReceiverService(this._ref, this._receiveController);

  final Ref _ref;
  final ReceiveController _receiveController;

  StreamSubscription<BluetoothSocket>? _subscription;

  Future<void> start() async {
    final bluetooth = _ref.notifier(bluetoothServiceProvider);
    await bluetooth.startServer();
    _subscription ??= bluetooth.incomingConnections.listen(_handleConnection);
  }

  Future<void> stop() async {
    await _subscription?.cancel();
    _subscription = null;
    await _ref.notifier(bluetoothServiceProvider).stopServer();
  }

  Future<void> _handleConnection(BluetoothSocket socket) async {
    final packetStream = BluetoothPacketStream(socket);
    final iterator = StreamIterator(packetStream.stream);
    try {
      await socket.ready;

      if (!await iterator.moveNext()) {
        return;
      }

      final firstPacket = iterator.current;
      if (firstPacket.type != BluetoothPacketType.handshakeRequest) {
        return;
      }

      final requestDto = PrepareUploadRequestDto.fromJson(jsonDecode(utf8.decode(firstPacket.payload)));
      final sender = _receiveController.buildBluetoothSenderDevice(requestDto);

      final response = await _receiveController.handleBluetoothPrepareUpload(sender: sender, dto: requestDto);
      if (response == null) {
        await sendJsonPacket(socket, BluetoothPacketType.error, {'message': 'Rejected'});
        return;
      }

      await sendJsonPacket(socket, BluetoothPacketType.handshakeResponse, response.toJson());

      while (await iterator.moveNext()) {
        final packet = iterator.current;
        if (packet.type != BluetoothPacketType.fileHeader) {
          continue;
        }

        final header = jsonDecode(utf8.decode(packet.payload)) as Map<String, dynamic>;
        final fileId = header['fileId'] as String?;
        final token = header['token'] as String?;
        final size = header['size'] as int?;
        if (fileId == null || token == null || size == null) {
          continue;
        }

        final controller = StreamController<List<int>>();
        final fileFuture = _receiveController.handleBluetoothFile(
          fileId: fileId,
          token: token,
          size: size,
          stream: controller.stream,
        );

        var remaining = size;
        while (remaining > 0 && await iterator.moveNext()) {
          final chunkPacket = iterator.current;
          if (chunkPacket.type == BluetoothPacketType.fileChunk) {
            controller.add(chunkPacket.payload);
            remaining -= chunkPacket.payload.length;
          } else if (chunkPacket.type == BluetoothPacketType.fileComplete) {
            break;
          }
        }

        await controller.close();
        await fileFuture;
      }
    } catch (_) {
      // ignore errors for now
    } finally {
      await iterator.cancel();
      await packetStream.dispose();
      await socket.close();
    }
  }
}
