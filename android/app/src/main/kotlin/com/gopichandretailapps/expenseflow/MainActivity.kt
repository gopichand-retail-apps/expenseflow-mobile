package com.gopichandretailapps.expenseflow

import android.app.Activity
import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private data class Transfer(
        val result: MethodChannel.Result,
        val file: File,
        val readLimit: Int?,
    )

    private var pending: Transfer? = null
    private val worker = Executors.newSingleThreadExecutor()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "expenseflow/documents")
            .setMethodCallHandler { call, result ->
                val read = call.method == "read"
                if (!read && call.method != "write") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                try {
                    check(pending == null)
                    val root = File(getDatabasePath("expenseflow.sqlite").parentFile,
                        "expenseflow-transfer").canonicalFile
                    val file = File(requireNotNull(call.argument<String>("path"))).canonicalFile
                    val staging = requireNotNull(file.parentFile)
                    require(staging.parentFile == root && staging.name.startsWith("transfer-"))
                    val limit = if (read) requireNotNull(call.argument<Int>("maxBytes")) else null
                    require(limit == null || limit in 1..(32 * 1024 * 1024))
                    val intent = Intent(if (read) Intent.ACTION_OPEN_DOCUMENT else Intent.ACTION_CREATE_DOCUMENT)
                        .addCategory(Intent.CATEGORY_OPENABLE)
                        .putExtra(Intent.EXTRA_LOCAL_ONLY, true)
                    if (read) {
                        intent.type = if (call.argument<Boolean>("image") == true) "image/*" else "*/*"
                    } else {
                        intent.type = requireNotNull(call.argument<String>("mime"))
                        intent.putExtra(Intent.EXTRA_TITLE, file.name)
                    }
                    pending = Transfer(result, file, limit)
                    try {
                        startActivityForResult(intent, DOCUMENT_REQUEST)
                    } catch (error: Exception) {
                        pending = null
                        throw error
                    }
                } catch (_: Exception) {
                    result.error("FILE_UNAVAILABLE", null, null)
                }
            }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != DOCUMENT_REQUEST) return
        val transfer = pending ?: return
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            pending = null
            transfer.result.success(false)
            return
        }
        worker.execute {
            val error = try {
                require(uri.scheme == "content")
                if (transfer.readLimit != null) {
                    requireNotNull(contentResolver.openInputStream(uri)).use { input ->
                        transfer.file.outputStream().use { output ->
                            val buffer = ByteArray(64 * 1024)
                            var total = 0
                            while (true) {
                                val count = input.read(buffer)
                                if (count < 0) break
                                total += count
                                if (total > transfer.readLimit) throw DocumentTooLarge()
                                output.write(buffer, 0, count)
                            }
                        }
                    }
                } else {
                    requireNotNull(contentResolver.openOutputStream(uri, "wt")).use { output ->
                        transfer.file.inputStream().use { it.copyTo(output) }
                    }
                }
                null
            } catch (_: DocumentTooLarge) {
                "FILE_TOO_LARGE"
            } catch (_: Exception) {
                "FILE_UNAVAILABLE"
            }
            runOnUiThread {
                pending = null
                if (error == null) transfer.result.success(true)
                else transfer.result.error(error, null, null)
            }
        }
    }

    override fun onDestroy() {
        worker.shutdown()
        super.onDestroy()
    }

    private class DocumentTooLarge : IOException()

    private companion object {
        const val DOCUMENT_REQUEST = 8421
    }
}
