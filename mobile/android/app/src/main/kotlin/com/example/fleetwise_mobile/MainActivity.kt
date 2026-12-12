package com.example.fleetwise_mobile

import android.app.Activity
import android.content.Intent
import android.net.Uri
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.android.FlutterActivity
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val channelName = "com.mxm.fleet/driver_photo"
    private var pendingResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                if (call.method != "pick") {
                    if (call.method == "shareCsv") {
                        val filename = call.argument<String>("filename") ?: "mxm-report.csv"
                        val contents = call.argument<String>("contents") ?: ""
                        val share = Intent(Intent.ACTION_SEND).apply {
                            type = "text/csv"
                            putExtra(Intent.EXTRA_SUBJECT, filename)
                            putExtra(Intent.EXTRA_TEXT, contents)
                        }
                        startActivity(Intent.createChooser(share, "Share fleet report"))
                        result.success(null)
                    } else {
                        result.notImplemented()
                    }
                    return@setMethodCallHandler
                }
                if (pendingResult != null) {
                    result.error("picker_busy", "The photo picker is already open.", null)
                    return@setMethodCallHandler
                }
                pendingResult = result
                val intent = Intent(Intent.ACTION_GET_CONTENT).apply {
                    type = "image/*"
                    addCategory(Intent.CATEGORY_OPENABLE)
                }
                startActivityForResult(Intent.createChooser(intent, "Choose driver photo"), 7412)
            }
    }

    @Deprecated("Deprecated in Android, retained for Flutter activity result compatibility")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != 7412) return
        val result = pendingResult ?: return
        pendingResult = null
        if (resultCode != Activity.RESULT_OK) {
            result.success(null)
            return
        }
        val uri: Uri? = data?.data
        if (uri == null) {
            result.success(null)
            return
        }
        try {
            val bytes = contentResolver.openInputStream(uri)?.use { it.readBytes() }
            result.success(bytes)
        } catch (error: Exception) {
            result.error("photo_read_failed", "Could not read the selected photo.", error.message)
        }
    }
}
