package com.gopichandretailapps.expenseflow

import android.app.Activity
import android.content.Intent
import android.os.StatFs
import android.provider.DocumentsContract
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private data class Transfer(
        val request: Int,
        val result: MethodChannel.Result,
        val file: File,
        val read: Boolean,
        val readLimit: Int?,
    )

    private var pending: Transfer? = null
    private val transfers by lazy { getSharedPreferences("document_transfer", MODE_PRIVATE) }
    private val worker = Executors.newSingleThreadExecutor()
    @Volatile private var closing = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        MethodChannel(messenger, "expenseflow/private-storage").setMethodCallHandler { call, result ->
            if (call.method != "hasRestoreSpace") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val bytes = call.argument<Number>("bytes")?.toLong()
            if (bytes == null || bytes < 0) {
                result.error("FILE_UNAVAILABLE", null, null)
                return@setMethodCallHandler
            }
            val enough = runCatching { availableBytes(getDatabasePath("expenseflow.sqlite").parentFile!!) >= bytes }
            enough.fold({ result.success(it) }, { result.error("FILE_UNAVAILABLE", null, null) })
        }
        MethodChannel(messenger, "expenseflow/documents")
            .setMethodCallHandler { call, result ->
                if (call.method == "consumeInterruption") {
                    val interrupted = pending == null && transfers.getInt(ACTIVE, 0) != 0
                    if (interrupted) transfers.edit().remove(ACTIVE).apply()
                    result.success(interrupted)
                    return@setMethodCallHandler
                }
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
                    val limit = if (read) call.argument<Int>("maxBytes") else null
                    val image = call.argument<Boolean>("image") == true
                    require(if (image) limit != null && limit in 1..(8 * 1024 * 1024) else limit == null)
                    val intent = Intent(if (read) Intent.ACTION_OPEN_DOCUMENT else Intent.ACTION_CREATE_DOCUMENT)
                        .addCategory(Intent.CATEGORY_OPENABLE)
                        .putExtra(Intent.EXTRA_LOCAL_ONLY, true)
                    if (read) {
                        intent.type = if (image) "image/*" else "*/*"
                    } else {
                        intent.type = requireNotNull(call.argument<String>("mime"))
                        intent.putExtra(Intent.EXTRA_TITLE, file.name)
                    }
                    val last = transfers.getInt(LAST, FIRST_REQUEST - 1)
                    val request = if (last >= LAST_REQUEST) FIRST_REQUEST else last + 1
                    // Persist only the request code. The old Flutter caller and URI cannot be replayed.
                    check(transfers.edit().putInt(LAST, request).putInt(ACTIVE, request).commit())
                    pending = Transfer(request, result, file, read, limit)
                    try {
                        startActivityForResult(intent, request)
                    } catch (error: Exception) {
                        finishTransfer(request)
                        throw error
                    }
                } catch (_: Exception) {
                    result.error("FILE_UNAVAILABLE", null, null)
                }
            }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        val transfer = pending ?: return
        if (requestCode != transfer.request) return
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            finishTransfer(transfer.request)
            transfer.result.success(false)
            return
        }
        worker.execute {
            val error = try {
                require(uri.scheme == "content")
                if (transfer.read) {
                    val staging = requireNotNull(transfer.file.parentFile)
                    requireNotNull(contentResolver.openInputStream(uri)).use { input ->
                        transfer.file.outputStream().use { output ->
                            val buffer = ByteArray(64 * 1024)
                            var total = 0L
                            while (true) {
                                check(!closing)
                                val count = input.read(buffer)
                                if (count < 0) break
                                total += count
                                if (transfer.readLimit != null && total > transfer.readLimit) {
                                    throw DocumentTooLarge()
                                }
                                if (availableBytes(staging) < count + TRANSFER_RESERVE) throw StorageFull()
                                output.write(buffer, 0, count)
                            }
                        }
                    }
                } else {
                    requireNotNull(contentResolver.openOutputStream(uri, "wt")).use { output ->
                        transfer.file.inputStream().use { input ->
                            val buffer = ByteArray(64 * 1024)
                            while (true) {
                                check(!closing)
                                val count = input.read(buffer)
                                if (count < 0) break
                                output.write(buffer, 0, count)
                            }
                        }
                    }
                }
                null
            } catch (_: DocumentTooLarge) {
                "FILE_TOO_LARGE"
            } catch (_: StorageFull) {
                "STORAGE_UNAVAILABLE"
            } catch (_: Exception) {
                if (!transfer.read && uri.scheme == "content") {
                    // CREATE_DOCUMENT returns a new document. Providers may refuse cleanup.
                    runCatching { DocumentsContract.deleteDocument(contentResolver, uri) }
                }
                "FILE_UNAVAILABLE"
            }
            runOnUiThread {
                if (!closing) {
                    finishTransfer(transfer.request)
                    if (error == null) transfer.result.success(true)
                    else transfer.result.error(error, null, null)
                }
            }
        }
    }

    override fun onDestroy() {
        closing = true
        worker.shutdown()
        super.onDestroy()
    }

    private fun finishTransfer(request: Int) {
        pending = null
        if (transfers.getInt(ACTIVE, 0) == request) transfers.edit().remove(ACTIVE).apply()
    }

    private fun availableBytes(directory: File) = StatFs(directory.path).availableBytes

    private class DocumentTooLarge : IOException()
    private class StorageFull : IOException()

    private companion object {
        const val FIRST_REQUEST = 8421
        const val LAST_REQUEST = 32767
        const val LAST = "last_request"
        const val ACTIVE = "active_request"
        const val TRANSFER_RESERVE = 8L * 1024 * 1024
    }
}
