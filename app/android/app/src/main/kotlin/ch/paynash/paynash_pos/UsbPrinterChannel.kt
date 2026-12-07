package ch.paynesh.paynesh_pos

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.hardware.usb.UsbConstants
import android.hardware.usb.UsbDevice
import android.hardware.usb.UsbDeviceConnection
import android.hardware.usb.UsbEndpoint
import android.hardware.usb.UsbInterface
import android.hardware.usb.UsbManager
import android.os.Build
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

/**
 * USB printers for the print bridge (change add-escpos-printers, design D9): lists devices with an interface of
 * class 7, asks for permission, and moves bytes over the bulk endpoints. Transfers run off the main thread.
 */
class UsbPrinterChannel(private val context: Context, messenger: BinaryMessenger) : MethodChannel.MethodCallHandler {

    private val channel = MethodChannel(messenger, "paynesh/usb")
    private val manager = context.getSystemService(Context.USB_SERVICE) as UsbManager
    private val io = Executors.newSingleThreadExecutor()
    private val main = android.os.Handler(android.os.Looper.getMainLooper())
    private val connections = mutableMapOf<Int, Open>()
    private var nextHandle = 1

    private class Open(
        val connection: UsbDeviceConnection,
        val iface: UsbInterface,
        val out: UsbEndpoint,
        val input: UsbEndpoint?,
    )

    init {
        channel.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "list" -> result.success(printers().map { describe(it) })
            "open" -> open(call, result)
            "write" -> background(result) {
                val open = connections[call.argument<Int>("handle")!!] ?: throw IllegalStateException("closed")
                val bytes = call.argument<ByteArray>("bytes")!!
                var sent = 0
                while (sent < bytes.size) {
                    val n = open.connection.bulkTransfer(open.out, bytes, sent, bytes.size - sent, 5000)
                    if (n <= 0) throw IllegalStateException("USB transfer failed")
                    sent += n
                }
                null
            }
            "read" -> background(result) {
                val open = connections[call.argument<Int>("handle")!!] ?: throw IllegalStateException("closed")
                val input = open.input ?: return@background null
                val buffer = ByteArray(64)
                val n = open.connection.bulkTransfer(input, buffer, buffer.size, call.argument<Int>("timeoutMs")!!)
                if (n <= 0) null else buffer[n - 1].toInt() and 0xFF
            }
            "close" -> {
                connections.remove(call.argument<Int>("handle")!!)?.let {
                    it.connection.releaseInterface(it.iface)
                    it.connection.close()
                }
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun background(result: MethodChannel.Result, work: () -> Any?) {
        io.execute {
            try {
                val value = work()
                main.post { result.success(value) }
            } catch (e: Exception) {
                main.post { result.error("usb", e.message, null) }
            }
        }
    }

    private fun printerInterface(device: UsbDevice): UsbInterface? =
        (0 until device.interfaceCount).map { device.getInterface(it) }
            .firstOrNull { it.interfaceClass == UsbConstants.USB_CLASS_PRINTER }

    private fun printers(): List<UsbDevice> = manager.deviceList.values.filter { printerInterface(it) != null }

    /** The serial number needs permission on Android 10 and later; without it, it is null. */
    private fun serial(device: UsbDevice): String? =
        try {
            device.serialNumber?.takeIf { it.isNotEmpty() }
        } catch (e: SecurityException) {
            null
        }

    private fun describe(device: UsbDevice): Map<String, Any?> = mapOf(
        "vendorId" to device.vendorId,
        "productId" to device.productId,
        "serial" to if (manager.hasPermission(device)) serial(device) else null,
        "name" to listOfNotNull(device.manufacturerName, device.productName).joinToString(" ").ifEmpty { "USB printer" },
    )

    private fun open(call: MethodCall, result: MethodChannel.Result) {
        val vendor = call.argument<Int>("vendorId")!!
        val product = call.argument<Int>("productId")!!
        val wanted = call.argument<String>("serial")
        val device = printers().firstOrNull {
            it.vendorId == vendor && it.productId == product &&
                (wanted == null || !manager.hasPermission(it) || serial(it) == wanted)
        }
        if (device == null) {
            result.error("usb", "USB printer not connected", null)
            return
        }
        if (manager.hasPermission(device)) {
            connect(device, result)
            return
        }
        val action = "ch.paynesh.USB_PERMISSION"
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(c: Context, intent: Intent) {
                context.unregisterReceiver(this)
                if (intent.getBooleanExtra(UsbManager.EXTRA_PERMISSION_GRANTED, false)) {
                    connect(device, result)
                } else {
                    result.error("usb", "USB permission denied", null)
                }
            }
        }
        val filter = IntentFilter(action)
        if (Build.VERSION.SDK_INT >= 33) {
            context.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            context.registerReceiver(receiver, filter)
        }
        val flags = if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0
        val intent = Intent(action).setPackage(context.packageName)
        manager.requestPermission(device, PendingIntent.getBroadcast(context, 0, intent, flags))
    }

    private fun connect(device: UsbDevice, result: MethodChannel.Result) {
        val iface = printerInterface(device)!!
        val endpoints = (0 until iface.endpointCount).map { iface.getEndpoint(it) }
            .filter { it.type == UsbConstants.USB_ENDPOINT_XFER_BULK }
        val out = endpoints.firstOrNull { it.direction == UsbConstants.USB_DIR_OUT }
        val connection = manager.openDevice(device)
        if (out == null || connection == null || !connection.claimInterface(iface, true)) {
            connection?.close()
            result.error("usb", "Cannot open the USB printer", null)
            return
        }
        val handle = nextHandle++
        connections[handle] = Open(connection, iface, out, endpoints.firstOrNull { it.direction == UsbConstants.USB_DIR_IN })
        result.success(handle)
    }
}
