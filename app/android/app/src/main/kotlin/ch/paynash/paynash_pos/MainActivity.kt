package ch.paynesh.paynesh_pos

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // USB printers for the print bridge (change add-escpos-printers, design D9).
        UsbPrinterChannel(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
    }
}
