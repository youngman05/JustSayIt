package com.example.just_say_it_mobile

import android.Manifest
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothSocket
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.ViewGroup

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterView
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.BufferedInputStream
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    companion object {
        private const val CONTROL_CHANNEL = "justsayit/bluetooth"
        private const val EVENTS_CHANNEL = "justsayit/bluetooth_events"
        private const val ADAPTER_EVENTS_CHANNEL = "justsayit/bluetooth_adapter_events"
        private const val KEYBOARD_SEND_CHANNEL = "justsayit/keyboard_send"
        private const val REQUEST_BLUETOOTH = 4101
        private const val DEFAULT_RFCOMM_CHANNEL = 10
        private const val MAX_MESSAGE_BYTES = 64 * 1024
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private val executor: ExecutorService = Executors.newFixedThreadPool(3)
    private val connectionLock = Any()
    private var eventSink: EventChannel.EventSink? = null
    private var adapterEventSink: EventChannel.EventSink? = null
    private var bluetoothStateReceiverRegistered = false
    private var socket: BluetoothSocket? = null
    private var connectionGeneration = 0
    private var pendingPermissionResult: MethodChannel.Result? = null
    private var keyboardSendChannel: MethodChannel? = null
    private var keyboardInputProxy: KeyboardSendInputProxy? = null
    private var keyboardSendEnabled = false
    private val bluetoothStateReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            if (intent?.action != BluetoothAdapter.ACTION_STATE_CHANGED) return
            val enabled = when (intent.getIntExtra(
                BluetoothAdapter.EXTRA_STATE,
                BluetoothAdapter.ERROR,
            )) {
                BluetoothAdapter.STATE_ON -> true
                BluetoothAdapter.STATE_OFF,
                BluetoothAdapter.STATE_TURNING_OFF -> false
                else -> return
            }
            adapterEventSink?.success(mapOf("enabled" to enabled))
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val flutterView = findViewById<FlutterView>(FLUTTER_VIEW_ID) ?: return
        val content = findViewById<ViewGroup>(android.R.id.content)
        val original = content.getChildAt(0) ?: return
        content.removeView(original)
        val proxy = KeyboardSendInputProxy(this, flutterView) { source ->
            keyboardSendChannel?.invokeMethod("submit", mapOf("source" to source))
        }
        proxy.addView(original, ViewGroup.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT,
            ViewGroup.LayoutParams.MATCH_PARENT,
        ))
        keyboardInputProxy = proxy
        setContentView(proxy)
        proxy.setSendEnabled(keyboardSendEnabled)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        keyboardSendChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger, KEYBOARD_SEND_CHANNEL,
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "setEnabled" -> {
                        val enabled = call.arguments as? Boolean
                        if (enabled == null) {
                            result.error("invalid_arguments", "enabled must be a boolean", null)
                        } else {
                            keyboardSendEnabled = enabled
                            keyboardInputProxy?.setSendEnabled(enabled)
                            result.success(null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        }

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, EVENTS_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    eventSink = events
                }

                override fun onCancel(arguments: Any?) {
                    eventSink = null
                }
            })

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, ADAPTER_EVENTS_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    adapterEventSink = events
                    registerBluetoothStateReceiver()
                }

                override fun onCancel(arguments: Any?) {
                    adapterEventSink = null
                    unregisterBluetoothStateReceiver()
                }
            })

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CONTROL_CHANNEL)
            .setMethodCallHandler { call, result -> handleMethod(call, result) }
    }

    private fun handleMethod(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "requestPermissions" -> requestBluetoothPermissions(result)
            "pairedDevices" -> listPairedDevices(result)
            "connect" -> connect(call, result)
            "send" -> send(call, result)
            "close" -> {
                closeSocket()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun requestBluetoothPermissions(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) {
            result.success(true)
            return
        }
        val required = arrayOf(
            Manifest.permission.BLUETOOTH_CONNECT,
            Manifest.permission.BLUETOOTH_SCAN,
        )
        val missing = required.filter {
            checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED
        }
        if (missing.isEmpty()) {
            result.success(true)
            return
        }
        pendingPermissionResult?.error("permission_pending", "蓝牙权限请求已在进行", null)
        pendingPermissionResult = result
        requestPermissions(missing.toTypedArray(), REQUEST_BLUETOOTH)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != REQUEST_BLUETOOTH) return
        val granted = grantResults.isNotEmpty() &&
            grantResults.all { it == PackageManager.PERMISSION_GRANTED }
        pendingPermissionResult?.success(granted)
        pendingPermissionResult = null
    }

    private fun hasBluetoothPermission(): Boolean {
        return Build.VERSION.SDK_INT < Build.VERSION_CODES.S ||
            checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) ==
            PackageManager.PERMISSION_GRANTED
    }

    @Suppress("MissingPermission")
    private fun listPairedDevices(result: MethodChannel.Result) {
        if (!hasBluetoothPermission()) {
            result.error("permission_denied", "未授予蓝牙权限", null)
            return
        }
        val adapter = BluetoothAdapter.getDefaultAdapter()
        if (adapter == null) {
            result.error("unavailable", "设备不支持蓝牙", null)
            return
        }
        result.success(adapter.bondedDevices.map { device ->
            mapOf("name" to (device.name ?: "未知设备"), "address" to device.address)
        })
    }

    private fun connect(call: MethodCall, result: MethodChannel.Result) {
        if (!hasBluetoothPermission()) {
            result.error("permission_denied", "未授予蓝牙权限", null)
            return
        }
        val address = call.argument<String>("address")?.trim()
        val channel = call.argument<Int>("channel") ?: DEFAULT_RFCOMM_CHANNEL
        if (address.isNullOrEmpty() || channel !in 1..30) {
            result.error("invalid_arguments", "蓝牙地址或通道无效", null)
            return
        }
        val (generation, previousSocket) = synchronized(connectionLock) {
            connectionGeneration += 1
            val previous = socket
            socket = null
            connectionGeneration to previous
        }
        closeBluetoothSocket(previousSocket)
        executor.execute {
            var nextSocket: BluetoothSocket? = null
            var connectionEstablished = false
            var readFailed = false
            try {
                @Suppress("MissingPermission")
                val adapter = BluetoothAdapter.getDefaultAdapter()
                if (adapter == null) throw IOException("设备不支持蓝牙")
                if (!adapter.isEnabled) throw IOException("请先打开手机蓝牙")
                @Suppress("MissingPermission")
                val device = adapter.getRemoteDevice(address)
                adapter.cancelDiscovery()
                val createdSocket = createRfcommSocket(device, channel)
                nextSocket = createdSocket
                val registered = synchronized(connectionLock) {
                    if (generation != connectionGeneration) {
                        false
                    } else {
                        socket = createdSocket
                        true
                    }
                }
                if (!registered) throw IOException("蓝牙连接已取消")
                createdSocket.connect()
                if (!isCurrentConnection(generation)) {
                    throw IOException("蓝牙连接已取消")
                }
                connectionEstablished = true
                postEvent(generation, mapOf("event" to "connected"))
                mainHandler.post {
                    if (isCurrentConnection(generation)) {
                        result.success(true)
                    } else {
                        result.error("connect_cancelled", "蓝牙连接已取消", null)
                    }
                }
                readLoop(generation, createdSocket)
            } catch (error: Throwable) {
                if (connectionEstablished) {
                    readFailed = true
                    postEvent(
                        generation,
                        mapOf(
                            "event" to "error",
                            "message" to (error.message ?: "蓝牙连接中断"),
                        ),
                    )
                } else {
                    mainHandler.post {
                        result.error(
                            "connect_failed",
                            error.message ?: "蓝牙连接失败",
                            null,
                        )
                    }
                }
            } finally {
                val shouldNotifyClosed = synchronized(connectionLock) {
                    if (socket === nextSocket) socket = null
                    generation == connectionGeneration && connectionEstablished
                }
                closeBluetoothSocket(nextSocket)
                if (shouldNotifyClosed && !readFailed) {
                    postEvent(generation, mapOf("event" to "closed"))
                }
            }
        }
    }

    @Suppress("DiscouragedPrivateApi", "MissingPermission")
    private fun createRfcommSocket(device: BluetoothDevice, channel: Int): BluetoothSocket {
        // Windows binds a fixed RFCOMM channel without an SDP UUID, so Android
        // must connect directly to the channel instead of looking up an SDP UUID.
        return try {
            val method = device.javaClass.getMethod(
                "createRfcommSocket",
                Int::class.javaPrimitiveType,
            )
            method.invoke(device, channel) as BluetoothSocket
        } catch (error: ReflectiveOperationException) {
            // Windows binds a fixed channel without registering an SDP UUID, so
            // the public UUID-based API cannot reach this server reliably.
            throw IOException("此 Android 版本不支持固定 RFCOMM 通道连接", error)
        }
    }

    private fun readLoop(generation: Int, nextSocket: BluetoothSocket) {
        val input = BufferedInputStream(nextSocket.inputStream)
        val buffer = ByteArrayOutputStream()
        while (isCurrentConnection(generation)) {
            val value = input.read()
            if (value < 0) break
            if (value == '\n'.code) {
                val message = buffer.toByteArray().toString(Charsets.UTF_8)
                buffer.reset()
                if (message.isNotEmpty()) {
                    postEvent(generation, mapOf("data" to message))
                }
            } else {
                buffer.write(value)
                if (buffer.size() > MAX_MESSAGE_BYTES) {
                    throw IOException("蓝牙消息过大")
                }
            }
        }
    }

    private fun send(call: MethodCall, result: MethodChannel.Result) {
        val message = call.arguments as? String
        val currentSocket = synchronized(connectionLock) { socket }
        if (message == null || currentSocket == null) {
            result.error("not_connected", "蓝牙尚未连接", null)
            return
        }
        executor.execute {
            try {
                currentSocket.outputStream.write((message + "\n").toByteArray(Charsets.UTF_8))
                currentSocket.outputStream.flush()
                mainHandler.post { result.success(null) }
            } catch (error: Throwable) {
                mainHandler.post {
                    result.error("send_failed", error.message ?: "蓝牙发送失败", null)
                }
            }
        }
    }

    private fun postEvent(generation: Int, value: Map<String, Any?>) {
        mainHandler.post {
            if (isCurrentConnection(generation)) eventSink?.success(value)
        }
    }

    private fun closeSocket() {
        val currentSocket = synchronized(connectionLock) {
            connectionGeneration += 1
            val current = socket
            socket = null
            current
        }
        closeBluetoothSocket(currentSocket)
    }

    private fun registerBluetoothStateReceiver() {
        if (bluetoothStateReceiverRegistered) return
        val filter = IntentFilter(BluetoothAdapter.ACTION_STATE_CHANGED)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(bluetoothStateReceiver, filter, Context.RECEIVER_EXPORTED)
        } else {
            @Suppress("DEPRECATION")
            registerReceiver(bluetoothStateReceiver, filter)
        }
        bluetoothStateReceiverRegistered = true
    }

    private fun unregisterBluetoothStateReceiver() {
        if (!bluetoothStateReceiverRegistered) return
        unregisterReceiver(bluetoothStateReceiver)
        bluetoothStateReceiverRegistered = false
    }

    private fun isCurrentConnection(generation: Int): Boolean =
        synchronized(connectionLock) { generation == connectionGeneration }

    private fun closeBluetoothSocket(value: BluetoothSocket?) {
        try {
            value?.close()
        } catch (_: IOException) {
        }
    }

    override fun onDestroy() {
        keyboardInputProxy?.setSendEnabled(false)
        keyboardInputProxy = null
        keyboardSendChannel?.setMethodCallHandler(null)
        keyboardSendChannel = null
        adapterEventSink = null
        unregisterBluetoothStateReceiver()
        closeSocket()
        executor.shutdownNow()
        super.onDestroy()
    }
}
