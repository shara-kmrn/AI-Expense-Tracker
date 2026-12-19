package com.example.expense_tracker

import android.app.Activity
import android.content.Intent
import android.net.Uri
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.IOException
import java.util.UUID

class MainActivity : FlutterActivity() {
    private var pickerResult: MethodChannel.Result? = null
    private var selection: Pair<String, Uri>? = null
    private val reportRequest = 602
    private val reportName = Regex("^expense-tracker-\\d{4}-\\d{2}-\\d{2}-\\d{4}-\\d{2}-\\d{2}\\.(pdf|csv)$")

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "expense_tracker/report_files")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "choose" -> {
                        val name = call.argument<String>("name")
                        val mime = call.argument<String>("mime")
                        if (pickerResult != null || name == null || !reportName.matches(name) ||
                            mime !in setOf("application/pdf", "text/csv")) {
                            result.error("invalid_selection", "Could not open the save dialog.", null)
                            return@setMethodCallHandler
                        }
                        selection = null
                        pickerResult = result
                        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = mime
                            putExtra(Intent.EXTRA_TITLE, name)
                        }
                        try {
                            startActivityForResult(intent, reportRequest)
                        } catch (_: android.content.ActivityNotFoundException) {
                            pickerResult = null
                            result.error("picker_unavailable", "File picker unavailable.", null)
                        }
                    }
                    "write" -> {
                        val destination = selection
                        val bytes = call.argument<ByteArray>("bytes")
                        if (destination == null || destination.first != call.argument<String>("selection") ||
                            bytes == null || bytes.isEmpty() || bytes.size > 8 * 1024 * 1024) {
                            result.error("invalid_file", "Could not save the report.", null)
                            return@setMethodCallHandler
                        }
                        selection = null
                        Thread {
                            try {
                                contentResolver.openOutputStream(destination.second, "wt")
                                    ?.use { it.write(bytes) } ?: throw IOException()
                                runOnUiThread { result.success(null) }
                            } catch (_: IOException) {
                                runOnUiThread { result.error("write_failed", "Could not save the report.", null) }
                            } catch (_: SecurityException) {
                                runOnUiThread { result.error("write_failed", "Could not access the selected file.", null) }
                            }
                        }.start()
                    }
                    else -> result.notImplemented()
                }
            }
    }

    @Deprecated("Overrides the Android activity result callback")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != reportRequest) return
        val result = pickerResult ?: return
        pickerResult = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri?.scheme != "content") {
            result.success(null)
            return
        }
        val key = UUID.randomUUID().toString()
        selection = key to uri
        result.success(key)
    }
}
