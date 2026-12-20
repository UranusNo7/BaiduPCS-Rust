package com.baidupcs.baidupcs_app

import android.Manifest
import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import android.provider.Settings
import androidx.activity.result.ActivityResult
import androidx.activity.result.ActivityResultCallback
import androidx.activity.result.ActivityResultLauncher
import androidx.activity.result.ActivityResultRegistry
import androidx.activity.result.contract.ActivityResultContract
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.app.ActivityOptionsCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.Executors

/**
 * Android-only MethodChannel bridge for the public Download folder bootstrap
 * and the system folder picker. Uses only platform APIs (no third-party
 * permission/picker plugin).
 *
 * Channel: `baidupcs/android_storage`
 * Methods:
 *  - getPublicDownloadDir -> absolute path of <shared Download>/BaiduPCS
 *  - hasStoragePermission -> Boolean (API 30+: isExternalStorageManager,
 *    older: WRITE_EXTERNAL_STORAGE runtime permission)
 *  - requestStoragePermission -> Boolean (waits for the system settings /
 *    runtime permission result, then re-checks; false when not granted)
 *  - ensureDirectory(path) -> Boolean (canonical path under shared storage,
 *    creates if needed, writes/deletes a probe file off the UI thread)
 *  - pickDirectory -> String? (ACTION_OPEN_DOCUMENT_TREE, cancel -> null,
 *    external-storage tree URI -> real filesystem path; unsupported provider
 *    -> PlatformException code `unsupported_provider`)
 */
class AndroidStorageBridge(
    private val activity: FlutterActivity,
) : MethodChannel.MethodCallHandler {

    companion object {
        const val CHANNEL = "baidupcs/android_storage"
        private const val AUTHORITY_EXTERNAL_STORAGE = "com.android.externalstorage.documents"
    }

    private class BridgeException(val code: String, override val message: String) : Exception(message)

    private val mainHandler = Handler(Looper.getMainLooper())
    private val ioExecutor = Executors.newSingleThreadExecutor()

    @Volatile
    private var disposed = false

    private var pendingPermissionResult: MethodChannel.Result? = null
    private var pendingPickResult: MethodChannel.Result? = null
    private val pendingIoResults = mutableListOf<MethodChannel.Result>()

    // FlutterActivity extends android.app.Activity (not ComponentActivity), so
    // it has no built-in registerForActivityResult. Use androidx's Activity
    // Result APIs through our own registry and forward onActivityResult /
    // onRequestPermissionsResult from MainActivity.
    private val resultRegistry: ActivityResultRegistry = object : ActivityResultRegistry() {
        override fun <I : Any?, O : Any?> onLaunch(
            requestCode: Int,
            contract: ActivityResultContract<I, O>,
            input: I,
            options: ActivityOptionsCompat?,
        ) {
            if (contract is ActivityResultContracts.RequestPermission) {
                activity.requestPermissions(arrayOf(input as String), requestCode)
            } else {
                val intent = contract.createIntent(activity, input)
                activity.startActivityForResult(intent, requestCode)
            }
        }
    }

    // All launchers are registered unconditionally in the bridge constructor.
    // Callbacks resolve only the one pending Result and clear it first, so a
    // result is answered at most once.
    private val managePermissionLauncher: ActivityResultLauncher<Intent> =
        resultRegistry.register(
            "baidupcs_manage_storage_permission",
            ActivityResultContracts.StartActivityForResult(),
            ActivityResultCallback<ActivityResult> { _ ->
                completePermission(hasStoragePermission())
            },
        )

    private val writePermissionLauncher: ActivityResultLauncher<String> =
        resultRegistry.register(
            "baidupcs_write_storage_permission",
            ActivityResultContracts.RequestPermission(),
            ActivityResultCallback<Boolean> { granted ->
                completePermission(granted && hasStoragePermission())
            },
        )

    private val pickerLauncher: ActivityResultLauncher<Intent> =
        resultRegistry.register(
            "baidupcs_pick_directory",
            ActivityResultContracts.StartActivityForResult(),
            ActivityResultCallback<ActivityResult> { activityResult ->
                handlePickerResult(activityResult.resultCode, activityResult.data)
            },
        )

    /** Forwarded from MainActivity.onActivityResult; true when it belonged to us. */
    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        return resultRegistry.dispatchResult(requestCode, resultCode, data)
    }

    /** Forwarded from MainActivity.onRequestPermissionsResult. */
    fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ): Boolean {
        val data = Intent()
            .putExtra("androidx.activity.result.contract.extra.PERMISSIONS", permissions)
            .putExtra(
                "androidx.activity.result.contract.extra.PERMISSION_GRANT_RESULTS",
                grantResults,
            )
        return resultRegistry.dispatchResult(requestCode, Activity.RESULT_OK, data)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (disposed) {
            runCatching { result.error("activity_destroyed", "页面已关闭，请重新尝试", null) }
            return
        }
        when (call.method) {
            "getPublicDownloadDir" -> runCatching { result.success(publicDownloadDir().absolutePath) }
                .onFailure { sendError(result, "io_error", "无法获取手机公共下载目录，请稍后重试") }
            "hasStoragePermission" -> runCatching { result.success(hasStoragePermission()) }
                .onFailure { sendError(result, "io_error", "无法读取存储权限状态，请稍后重试") }
            "requestStoragePermission" -> handleRequestStoragePermission(result)
            "ensureDirectory" -> handleEnsureDirectory(call, result)
            "pickDirectory" -> handlePickDirectory(result)
            else -> result.notImplemented()
        }
    }

    private fun publicDownloadDir(): File =
        File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), "BaiduPCS")

    private fun hasStoragePermission(): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            Environment.isExternalStorageManager()
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            activity.checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) ==
                PackageManager.PERMISSION_GRANTED
        } else {
            true
        }
    }

    private fun handleRequestStoragePermission(result: MethodChannel.Result) {
        if (pendingPermissionResult != null || pendingPickResult != null) {
            result.error("storage_busy", "上一个系统授权或文件夹选择操作尚未完成，请稍候重试", null)
            return
        }
        if (hasStoragePermission()) {
            result.success(true)
            return
        }
        pendingPermissionResult = result
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                val appSettings = Intent(
                    Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION,
                    Uri.parse("package:${activity.packageName}"),
                )
                try {
                    managePermissionLauncher.launch(appSettings)
                } catch (_: ActivityNotFoundException) {
                    try {
                        managePermissionLauncher.launch(
                            Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION),
                        )
                    } catch (_: ActivityNotFoundException) {
                        failPendingPermission(
                            "activity_unavailable",
                            "无法打开所有文件访问权限设置页，请检查系统环境后重试",
                        )
                    }
                }
            } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                writePermissionLauncher.launch(Manifest.permission.WRITE_EXTERNAL_STORAGE)
            } else {
                completePermission(true)
            }
        } catch (_: SecurityException) {
            failPendingPermission(
                "activity_unavailable",
                "无法打开所有文件访问权限设置页，请检查系统环境后重试",
            )
        } catch (_: Exception) {
            failPendingPermission(
                "activity_unavailable",
                "无法打开所有文件访问权限设置页，请检查系统环境后重试",
            )
        }
    }

    private fun completePermission(granted: Boolean) {
        val pending = pendingPermissionResult ?: return
        pendingPermissionResult = null
        if (disposed) return
        runCatching { pending.success(granted) }
    }

    private fun failPendingPermission(code: String, message: String) {
        val pending = pendingPermissionResult ?: return
        pendingPermissionResult = null
        if (disposed) return
        runCatching { pending.error(code, message, null) }
    }

    private fun handlePickDirectory(result: MethodChannel.Result) {
        if (pendingPermissionResult != null || pendingPickResult != null) {
            result.error("storage_busy", "上一个系统授权或文件夹选择操作尚未完成，请稍候重试", null)
            return
        }
        if (!hasStoragePermission()) {
            result.error(
                "permission_denied",
                "需要授予“所有文件访问权限”才能选择公共文件夹，请在系统设置中开启后重试",
                null,
            )
            return
        }
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
            addFlags(
                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                    Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION or
                    Intent.FLAG_GRANT_PREFIX_URI_PERMISSION,
            )
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                runCatching {
                    putExtra(
                        DocumentsContract.EXTRA_INITIAL_URI,
                        DocumentsContract.buildDocumentUri(
                            AUTHORITY_EXTERNAL_STORAGE,
                            "primary:Download",
                        ),
                    )
                }
            }
        }
        pendingPickResult = result
        try {
            pickerLauncher.launch(intent)
        } catch (_: ActivityNotFoundException) {
            failPendingPick(
                "activity_unavailable",
                "无法打开系统文件夹选择器，请检查系统环境后重试",
            )
        } catch (_: SecurityException) {
            failPendingPick(
                "activity_unavailable",
                "无法打开系统文件夹选择器，请检查系统环境后重试",
            )
        } catch (_: Exception) {
            failPendingPick(
                "activity_unavailable",
                "无法打开系统文件夹选择器，请检查系统环境后重试",
            )
        }
    }

    private fun failPendingPick(code: String, message: String) {
        val pending = pendingPickResult ?: return
        pendingPickResult = null
        if (disposed) return
        runCatching { pending.error(code, message, null) }
    }

    private fun handlePickerResult(resultCode: Int, data: Intent?) {
        val pending = pendingPickResult ?: return
        pendingPickResult = null
        if (disposed) return
        if (resultCode != Activity.RESULT_OK) {
            runCatching { pending.success(null) }
            return
        }
        val uri = data?.data
        if (uri == null) {
            runCatching { pending.success(null) }
            return
        }
        try {
            try {
                activity.contentResolver.takePersistableUriPermission(
                    uri,
                    Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION,
                )
            } catch (_: SecurityException) {
                // Read/write may still work directly with MANAGE_EXTERNAL_STORAGE;
                // a persisted URI grant is best-effort only.
            } catch (_: IllegalArgumentException) {
                // Some providers do not offer persistable grants; ignore.
            }
            val path = mapTreeUriToPath(uri)
            runCatching { pending.success(path) }
        } catch (error: BridgeException) {
            runCatching { pending.error(error.code, error.message, null) }
        } catch (_: Exception) {
            runCatching {
                pending.error(
                    "invalid_path",
                    "无法读取所选文件夹的本地路径，请选择手机内部存储中的文件夹",
                    null,
                )
            }
        }
    }

    /**
     * Maps an external-storage tree document id to a real path:
     *  - `primary:<relative>` -> <shared storage>/<relative>
     *  - `raw:/storage/...` -> that absolute path, validated under shared storage
     *  - `<volumeId>:<relative>` -> /storage/<volumeId>/<relative> when mounted
     * Any other provider (cloud/Drive/Downloads provider, etc.) is rejected with
     * `unsupported_provider`.
     */
    private fun mapTreeUriToPath(uri: Uri): String {
        val authority = uri.authority
        if (authority != AUTHORITY_EXTERNAL_STORAGE) {
            throw BridgeException("unsupported_provider", "请选择手机内部存储中的文件夹")
        }
        val documentId = try {
            DocumentsContract.getTreeDocumentId(uri)
        } catch (_: Exception) {
            throw BridgeException("unsupported_provider", "请选择手机内部存储中的文件夹")
        }
        val colon = documentId.indexOf(':')
        if (colon <= 0) {
            throw BridgeException("unsupported_provider", "请选择手机内部存储中的文件夹")
        }
        val volumeId = documentId.substring(0, colon)
        val relative = documentId.substring(colon + 1)
        if (relative.startsWith("/") || relative.split('/').any { it == ".." }) {
            if (volumeId != "raw") {
                throw BridgeException(
                    "invalid_path",
                    "所选路径不在手机公共存储中，请选择手机内部存储中的文件夹",
                )
            }
        }
        val sharedRoot = try {
            File(Environment.getExternalStorageDirectory().canonicalPath).canonicalFile
        } catch (_: Exception) {
            throw BridgeException("unsupported_provider", "无法访问手机公共存储，请稍后重试")
        }
        val sharedPath = sharedRoot.canonicalPath.trimEnd('/')

        return when {
            volumeId == "primary" -> {
                if (relative.startsWith("/") || relative.split('/').any { it == ".." }) {
                    throw BridgeException(
                        "invalid_path",
                        "所选路径不在手机公共存储中，请选择手机内部存储中的文件夹",
                    )
                }
                val candidate = if (relative.isEmpty()) sharedRoot else File(sharedRoot, relative)
                val canonical = candidate.canonicalFile
                if (!isWithin(canonical, sharedPath)) {
                    throw BridgeException(
                        "invalid_path",
                        "所选路径不在手机公共存储中，请选择手机内部存储中的文件夹",
                    )
                }
                preparePickedDirectory(canonical)
            }
            volumeId == "raw" -> {
                if (relative.isEmpty() || !relative.startsWith("/")) {
                    throw BridgeException(
                        "invalid_path",
                        "所选路径不在手机公共存储中，请选择手机内部存储中的文件夹",
                    )
                }
                val canonical = File(relative).canonicalFile
                if (!isWithin(canonical, sharedPath)) {
                    throw BridgeException(
                        "invalid_path",
                        "所选路径不在手机公共存储中，请选择手机内部存储中的文件夹",
                    )
                }
                preparePickedDirectory(canonical)
            }
            else -> {
                if (!volumeId.matches(Regex("^[A-Za-z0-9_-]+$")) ||
                    relative.startsWith("/") ||
                    relative.split('/').any { it == ".." }
                ) {
                    throw BridgeException("unsupported_provider", "请选择手机内部存储中的文件夹")
                }
                val volumeRoot = File("/storage", volumeId)
                if (!volumeRoot.exists() || !volumeRoot.isDirectory) {
                    throw BridgeException("unsupported_provider", "请选择手机内部存储中的文件夹")
                }
                val candidate = if (relative.isEmpty()) volumeRoot else File(volumeRoot, relative)
                val canonical = candidate.canonicalFile
                val volumePath = volumeRoot.canonicalPath.trimEnd('/')
                if (!isWithin(canonical, volumePath)) {
                    throw BridgeException(
                        "invalid_path",
                        "所选路径不在手机公共存储中，请选择手机内部存储中的文件夹",
                    )
                }
                preparePickedDirectory(canonical)
            }
        }
    }

    private fun isWithin(candidate: File, rootPath: String): Boolean {
        val path = candidate.canonicalPath.trimEnd('/')
        return path == rootPath || path.startsWith("$rootPath/")
    }

    private fun preparePickedDirectory(directory: File): String {
        var target = directory
        if (!target.exists()) {
            val created = try {
                target.mkdirs()
            } catch (_: Exception) {
                false
            }
            if (!created && !target.isDirectory) {
                throw BridgeException(
                    "invalid_path",
                    "所选文件夹无法访问，请选择手机内部存储中的其他文件夹",
                )
            }
        }
        if (!target.isDirectory) {
            throw BridgeException("invalid_path", "所选路径不是文件夹，请重新选择")
        }
        target = target.canonicalFile
        return target.path
    }

    private fun handleEnsureDirectory(call: MethodCall, result: MethodChannel.Result) {
        val rawPath = call.argument<String>("path")
        if (rawPath == null || rawPath.trim().isEmpty()) {
            result.error("invalid_argument", "目录路径不能为空", null)
            return
        }
        pendingIoResults.add(result)
        ioExecutor.execute {
            var writable = false
            var errorCode: String? = null
            var errorMessage: String? = null
            try {
                writable = ensureDirectoryBlocking(rawPath)
            } catch (error: BridgeException) {
                errorCode = error.code
                errorMessage = error.message
            } catch (_: Exception) {
                writable = false
            }
            val code = errorCode
            val message = errorMessage
            val ok = writable
            mainHandler.post {
                // If dispose() already answered/cleared this Result, never reply twice.
                if (!pendingIoResults.remove(result)) return@post
                if (disposed) return@post
                if (code != null) {
                    runCatching {
                        result.error(code, message ?: "无法准备所选文件夹，请稍后重试", null)
                    }
                } else {
                    runCatching { result.success(ok) }
                }
            }
        }
    }

    private fun ensureDirectoryBlocking(rawPath: String): Boolean {
        val raw = rawPath.trim()
        if (raw.isEmpty()) {
            throw BridgeException("invalid_argument", "目录路径不能为空")
        }
        if (raw.split('/').any { it == ".." }) {
            throw BridgeException(
                "invalid_path",
                "所选路径不在手机公共存储中，请选择手机内部存储中的文件夹",
            )
        }
        val candidate = File(raw)
        if (!candidate.isAbsolute) {
            throw BridgeException(
                "invalid_path",
                "所选路径不在手机公共存储中，请选择手机内部存储中的文件夹",
            )
        }
        val sharedRoot = File(Environment.getExternalStorageDirectory().canonicalPath).canonicalFile
        val sharedPath = sharedRoot.canonicalPath.trimEnd('/')
        val canonical = candidate.canonicalFile
        if (!isWithin(canonical, sharedPath)) {
            throw BridgeException(
                "invalid_path",
                "所选路径不在手机公共存储中，请选择手机内部存储中的文件夹",
            )
        }
        if (canonical.exists() && !canonical.isDirectory) {
            return false
        }
        if (!canonical.exists()) {
            val created = try {
                canonical.mkdirs()
            } catch (_: Exception) {
                false
            }
            if (!created && !canonical.isDirectory) return false
        }
        if (!canonical.isDirectory) return false
        var probe: File? = null
        var success = false
        try {
            probe = File(
                canonical,
                ".baidupcs_write_probe_${System.nanoTime()}_${android.os.Process.myPid()}",
            )
            FileOutputStream(probe).use { output ->
                output.write(byteArrayOf(0x70, 0x63, 0x73))
                output.flush()
                output.fd.sync()
            }
            success = true
        } catch (_: Exception) {
            success = false
        } finally {
            val createdProbe = probe
            if (createdProbe != null && createdProbe.exists()) {
                runCatching { createdProbe.delete() }
            }
        }
        if (probe != null && probe.exists()) {
            // Temporary probe could not be removed: do not claim writable.
            return false
        }
        return success
    }

    private fun sendError(result: MethodChannel.Result, code: String, message: String) {
        if (disposed) return
        runCatching { result.error(code, message, null) }
    }

    /**
     * Called from Activity.onDestroy. Pending method results are completed once
     * with a readable error; later launcher/IO callbacks become no-ops.
     */
    fun dispose() {
        if (disposed) return
        disposed = true
        val permission = pendingPermissionResult
        pendingPermissionResult = null
        if (permission != null) {
            runCatching { permission.error("activity_destroyed", "页面已关闭，请重新尝试", null) }
        }
        val picker = pendingPickResult
        pendingPickResult = null
        if (picker != null) {
            runCatching { picker.error("activity_destroyed", "页面已关闭，请重新尝试", null) }
        }
        val ios = pendingIoResults.toList()
        pendingIoResults.clear()
        for (pending in ios) {
            runCatching { pending.error("activity_destroyed", "页面已关闭，请重新尝试", null) }
        }
        ioExecutor.shutdownNow()
    }
}
