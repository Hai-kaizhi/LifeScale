package com.lifescale.lifescale_mobile

import android.app.Activity
import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "lifescale/file_export"
        private const val CREATE_DOCUMENT_REQUEST = 2301
    }

    private var pendingResult: MethodChannel.Result? = null
    private var pendingSourcePath: String? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler(::handleMethodCall)
    }

    private fun handleMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "saveDocument") {
            result.notImplemented()
            return
        }
        if (pendingResult != null) {
            result.success(mapOf("status" to "failed", "message" to "已有保存操作正在进行"))
            return
        }
        val sourcePath = call.argument<String>("sourcePath")
        val suggestedName = call.argument<String>("suggestedName")
        if (sourcePath.isNullOrBlank() || suggestedName.isNullOrBlank() || !File(sourcePath).isFile) {
            result.success(mapOf("status" to "failed", "message" to "临时导出文件不存在"))
            return
        }
        pendingResult = result
        pendingSourcePath = sourcePath
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "application/zip"
            putExtra(Intent.EXTRA_TITLE, suggestedName)
        }
        startActivityForResult(intent, CREATE_DOCUMENT_REQUEST)
    }

    @Deprecated("Deprecated in Android")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != CREATE_DOCUMENT_REQUEST) return
        val result = pendingResult ?: return
        val sourcePath = pendingSourcePath
        pendingResult = null
        pendingSourcePath = null
        if (resultCode != Activity.RESULT_OK || data?.data == null) {
            result.success(mapOf("status" to "cancelled"))
            return
        }
        try {
            val output = contentResolver.openOutputStream(data.data!!, "w")
                ?: throw IllegalStateException("无法打开目标文件")
            output.use { sink ->
                FileInputStream(File(sourcePath!!)).use { input ->
                    input.copyTo(sink, 64 * 1024)
                    sink.flush()
                }
            }
            result.success(mapOf("status" to "completed"))
        } catch (error: Exception) {
            result.success(mapOf("status" to "failed", "message" to (error.message ?: "系统保存失败")))
        }
    }

}
