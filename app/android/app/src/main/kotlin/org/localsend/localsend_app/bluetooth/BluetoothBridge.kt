package org.localsend.localsend_app.bluetooth

import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothServerSocket
import android.bluetooth.BluetoothSocket
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.IOException
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import kotlin.concurrent.thread

private const val METHOD_CHANNEL = "org.localsend.bluetooth/methods"
private const val SCAN_CHANNEL = "org.localsend.bluetooth/scan"
private const val TRANSPORT_CHANNEL = "org.localsend.bluetooth/transport"
private val SERVICE_UUID: UUID = UUID.fromString("b32b44e5-9b3a-4fda-a2c7-3e6c2e7a0f5b")

class BluetoothBridge(private val context: Context, messenger: BinaryMessenger) : MethodChannel.MethodCallHandler {

    private val adapter: BluetoothAdapter? = BluetoothAdapter.getDefaultAdapter()
    private val methodChannel = MethodChannel(messenger, METHOD_CHANNEL).apply {
        setMethodCallHandler(this@BluetoothBridge)
    }
    private val scanChannel = EventChannel(messenger, SCAN_CHANNEL)
    private val transportChannel = EventChannel(messenger, TRANSPORT_CHANNEL)

    private var scanSink: EventChannel.EventSink? = null
    private var transportSink: EventChannel.EventSink? = null
    private var scanReceiverRegistered = false
    private var serverThread: ServerThread? = null
    private val connections = ConcurrentHashMap<String, ConnectionHolder>()

    init {
        scanChannel.setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                scanSink = events
            }

            override fun onCancel(arguments: Any?) {
                scanSink = null
            }
        })

        transportChannel.setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                transportSink = events
            }

            override fun onCancel(arguments: Any?) {
                transportSink = null
            }
        })
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "isSupported" -> result.success(adapter != null)
            "startScan" -> {
                startScan()
                result.success(null)
            }
            "stopScan" -> {
                stopScan()
                result.success(null)
            }
            "startServer" -> {
                startServer()
                result.success(null)
            }
            "stopServer" -> {
                stopServer()
                result.success(null)
            }
            "connect" -> {
                val address = call.argument<String>("address")
                if (address == null) {
                    result.error("invalid_args", "Missing address", null)
                    return
                }
                connect(address, result)
            }
            "disconnect" -> {
                val id = call.argument<String>("connectionId")
                if (id != null) {
                    disconnect(id)
                }
                result.success(null)
            }
            "write" -> {
                val id = call.argument<String>("connectionId")
                val bytes = call.argument<ByteArray>("bytes")
                if (id == null || bytes == null) {
                    result.error("invalid_args", "Missing connectionId or bytes", null)
                    return
                }
                write(id, bytes)
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun startScan() {
        val adapter = adapter ?: return
        if (!scanReceiverRegistered) {
            val filter = IntentFilter(BluetoothDevice.ACTION_FOUND)
            context.registerReceiver(scanReceiver, filter)
            scanReceiverRegistered = true
        }
        adapter.cancelDiscovery()
        adapter.startDiscovery()
    }

    private fun stopScan() {
        if (scanReceiverRegistered) {
            context.unregisterReceiver(scanReceiver)
            scanReceiverRegistered = false
        }
        adapter?.cancelDiscovery()
    }

    private fun startServer() {
        if (serverThread != null) {
            return
        }
        val adapter = adapter ?: return
        serverThread = ServerThread(adapter)
        serverThread?.start()
    }

    private fun stopServer() {
        serverThread?.cancel()
        serverThread = null
    }

    private fun connect(address: String, result: MethodChannel.Result) {
        val adapter = adapter ?: run {
            result.error("unavailable", "Bluetooth unsupported", null)
            return
        }
        val device = adapter.getRemoteDevice(address)
        thread {
            try {
                val socket = device.createInsecureRfcommSocketToServiceRecord(SERVICE_UUID)
                adapter.cancelDiscovery()
                socket.connect()
                val id = UUID.randomUUID().toString()
                registerConnection(id, socket)
                sendTransportEvent(
                    mapOf(
                        "type" to "connected",
                        "connectionId" to id,
                        "address" to device.address,
                        "name" to device.name,
                    ),
                )
                result.success(id)
            } catch (e: IOException) {
                result.error("connect_failed", e.message, null)
            }
        }
    }

    private fun disconnect(connectionId: String) {
        val holder = connections.remove(connectionId)
        holder?.close()
    }

    private fun write(connectionId: String, bytes: ByteArray) {
        val holder = connections[connectionId] ?: return
        try {
            holder.output.write(bytes)
            holder.output.flush()
        } catch (_: IOException) {
            disconnect(connectionId)
            sendTransportEvent(
                mapOf(
                    "type" to "disconnected",
                    "connectionId" to connectionId,
                ),
            )
        }
    }

    private fun registerConnection(id: String, socket: BluetoothSocket) {
        val holder = ConnectionHolder(id, socket, transportSink) {
            connections.remove(it)
        }
        connections[id] = holder
        holder.start()
    }

    private fun sendTransportEvent(event: Map<String, Any?>) {
        transportSink?.success(event)
    }

    private val scanReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            if (intent?.action != BluetoothDevice.ACTION_FOUND) {
                return
            }
            val device: BluetoothDevice? = intent.getParcelableExtra(BluetoothDevice.EXTRA_DEVICE)
            val rssi = intent.getShortExtra(BluetoothDevice.EXTRA_RSSI, Short.MIN_VALUE).toInt()
            if (device != null) {
                scanSink?.success(
                    mapOf(
                        "event" to "found",
                        "id" to device.address,
                        "address" to device.address,
                        "name" to device.name,
                        "deviceClass" to device.bluetoothClass?.deviceClass,
                        "deviceType" to if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.JELLY_BEAN_MR2) device.type else null,
                        "rssi" to rssi,
                    ),
                )
            }
        }
    }

    private inner class ServerThread(private val adapter: BluetoothAdapter) : Thread() {
        private var serverSocket: BluetoothServerSocket? = null

        init {
            try {
                serverSocket = adapter.listenUsingInsecureRfcommWithServiceRecord("LocalSend", SERVICE_UUID)
            } catch (_: IOException) {
                serverSocket = null
            }
        }

        override fun run() {
            while (true) {
                val socket = try {
                    serverSocket?.accept() ?: break
                } catch (_: IOException) {
                    break
                }
                val id = UUID.randomUUID().toString()
                registerConnection(id, socket)
                sendTransportEvent(
                    mapOf(
                        "type" to "incoming",
                        "connectionId" to id,
                        "address" to socket.remoteDevice.address,
                        "name" to socket.remoteDevice.name,
                    ),
                )
            }
        }

        fun cancel() {
            try {
                serverSocket?.close()
            } catch (_: IOException) {
            }
        }
    }

    private class ConnectionHolder(
        val id: String,
        private val socket: BluetoothSocket,
        private val sink: EventChannel.EventSink?,
        private val onClose: (String) -> Unit,
    ) {
        val input = socket.inputStream
        val output = socket.outputStream
        private var running = true

        fun start() {
            thread {
                val buffer = ByteArray(64 * 1024)
                try {
                    while (running) {
                        val count = input.read(buffer)
                        if (count == -1) {
                            break
                        }
                        val data = buffer.copyOf(count)
                        sink?.success(
                            mapOf(
                                "type" to "data",
                                "connectionId" to id,
                                "bytes" to data,
                            ),
                        )
                    }
                } catch (_: IOException) {
                } finally {
                    sink?.success(
                        mapOf(
                            "type" to "disconnected",
                            "connectionId" to id,
                        ),
                    )
                    close()
                }
            }
        }

        fun close() {
            running = false
            try {
                socket.close()
            } catch (_: IOException) {
            } finally {
                onClose(id)
            }
        }
    }
}
