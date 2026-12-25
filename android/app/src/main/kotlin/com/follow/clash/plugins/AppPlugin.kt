package com.follow.clash.plugins

import android.Manifest
import android.app.Activity
import android.app.ActivityManager
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.ComponentInfo
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.VpnService
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import android.widget.Toast
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.content.ContextCompat.getSystemService
import androidx.core.content.FileProvider
import androidx.core.content.pm.ShortcutManagerCompat
import com.android.tools.smali.dexlib2.dexbacked.DexBackedDexFile
import com.follow.clash.FlClashApplication
import com.follow.clash.GlobalState
import com.follow.clash.RunState
import com.follow.clash.extensions.awaitResult
import com.follow.clash.extensions.getBase64
import com.follow.clash.models.Package
import com.google.gson.Gson
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodChannel.Result
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File
import java.lang.ref.WeakReference
import java.security.KeyStore
import java.security.MessageDigest
import java.util.zip.ZipFile
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

class AppPlugin : FlutterPlugin, MethodChannel.MethodCallHandler, ActivityAware {

    private var activityRef: WeakReference<Activity>? = null

    private lateinit var channel: MethodChannel

    private lateinit var scope: CoroutineScope

    private var vpnCallBack: ((Boolean) -> Unit)? = null

    private val iconMap = mutableMapOf<String, String?>()

    private val packages = mutableListOf<Package>()

    private val skipPrefixList = listOf(
        "com.google",
        "com.android.chrome",
        "com.android.vending",
        "com.microsoft",
        "com.apple",
        "com.zhiliaoapp.musically", // Banned by China
    )

    private val chinaAppPrefixList = listOf(
        "com.tencent",
        "com.alibaba",
        "com.umeng",
        "com.qihoo",
        "com.ali",
        "com.alipay",
        "com.amap",
        "com.sina",
        "com.weibo",
        "com.vivo",
        "com.xiaomi",
        "com.huawei",
        "com.taobao",
        "com.secneo",
        "s.h.e.l.l",
        "com.stub",
        "com.kiwisec",
        "com.secshell",
        "com.wrapper",
        "cn.securitystack",
        "com.mogosec",
        "com.secoen",
        "com.netease",
        "com.mx",
        "com.qq.e",
        "com.baidu",
        "com.bytedance",
        "com.bugly",
        "com.miui",
        "com.oppo",
        "com.coloros",
        "com.iqoo",
        "com.meizu",
        "com.gionee",
        "cn.nubia",
        "com.oplus",
        "andes.oplus",
        "com.unionpay",
        "cn.wps"
    )

    private val chinaAppRegex by lazy {
        ("(" + chinaAppPrefixList.joinToString("|").replace(".", "\\.") + ").*").toRegex()
    }

    private companion object {
        const val SECRET_ALIAS = "cloud.saved.password"
        const val SECRET_CIPHER = "AES/GCM/NoPadding"
        const val SECRET_TAG = "aks1:"
        const val SECRET_IV = 12
    }

    val VPN_PERMISSION_REQUEST_CODE = 1001

    val NOTIFICATION_PERMISSION_REQUEST_CODE = 1002

    private var isBlockNotification: Boolean = false

    override fun onAttachedToEngine(flutterPluginBinding: FlutterPlugin.FlutterPluginBinding) {
        scope = CoroutineScope(Dispatchers.Default)
        channel = MethodChannel(flutterPluginBinding.binaryMessenger, "app")
        channel.setMethodCallHandler(this)
        // Retire the old launcher action on upgrade. Leave unrelated actions intact.
        runCatching {
            val context = flutterPluginBinding.applicationContext
            ShortcutManagerCompat.removeDynamicShortcuts(context, listOf("toggle"))
            ShortcutManagerCompat.disableShortcuts(context, listOf("toggle"), null)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
        scope.cancel()
    }

    private fun tip(message: String?) {
        if (GlobalState.flutterEngine == null) {
            Toast.makeText(FlClashApplication.getAppContext(), message, Toast.LENGTH_LONG).show()
        }
    }

    // Restrict this check to Android's own verdict for physical Wi-Fi networks.
    // It needs no location permission and never sends a probe outside the tunnel.
    @Suppress("DEPRECATION")
    private fun needsWifiLogin(): Boolean? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return false
        val cm = activityRef?.get()?.getSystemService(ConnectivityManager::class.java)
            ?: return null
        return runCatching {
            val physical = cm.allNetworks.mapNotNull { cm.getNetworkCapabilities(it) }
                .filter { it.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN) }
            val wifi = physical.filter { it.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) }
            val candidates = wifi.ifEmpty { physical }
            when {
                wifi.any { it.hasCapability(NetworkCapabilities.NET_CAPABILITY_CAPTIVE_PORTAL) &&
                    !it.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED) } -> true
                candidates.any { it.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED) } -> false
                // During handover the old portal flag can disappear before validation.
                else -> null
            }
        }.getOrNull()
    }

    private fun openNetworkSettings(wifi: Boolean): Boolean {
        val activity = activityRef?.get() ?: return false
        val action = if (wifi) Settings.ACTION_WIFI_SETTINGS else Settings.ACTION_VPN_SETTINGS
        return listOf(action, Settings.ACTION_WIRELESS_SETTINGS).any {
            runCatching { activity.startActivity(Intent(it)) }.isSuccess
        }
    }

    // The key never leaves Android Keystore. Only the ciphertext reaches preferences.
    private fun secretKey(create: Boolean): SecretKey? {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (store.getKey(SECRET_ALIAS, null) as? SecretKey)?.let { return it }
        if (!create || Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return null
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        generator.init(
            KeyGenParameterSpec.Builder(
                SECRET_ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
            ).setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256).build()
        )
        return generator.generateKey()
    }

    private fun sealSecret(value: String): String? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return null
        val cipher = Cipher.getInstance(SECRET_CIPHER)
        cipher.init(Cipher.ENCRYPT_MODE, secretKey(true))
        val body = cipher.doFinal(value.toByteArray(Charsets.UTF_8))
        return SECRET_TAG + Base64.encodeToString(cipher.iv + body, Base64.NO_WRAP)
    }

    private fun openSecret(sealed: String): String? {
        if (!sealed.startsWith(SECRET_TAG)) return null
        val key = secretKey(false) ?: return null
        val data = Base64.decode(sealed.removePrefix(SECRET_TAG), Base64.NO_WRAP)
        if (data.size <= SECRET_IV) return null
        val cipher = Cipher.getInstance(SECRET_CIPHER)
        cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, data, 0, SECRET_IV))
        return String(cipher.doFinal(data, SECRET_IV, data.size - SECRET_IV), Charsets.UTF_8)
    }

    // Keystore can take a while on some phones, so keep it off the main thread.
    private fun replySecret(result: Result, work: () -> String?) {
        scope.launch {
            val outcome = runCatching(work)
            withContext(Dispatchers.Main) {
                outcome.fold(
                    { result.success(it) },
                    { result.error("secret", it.javaClass.simpleName, null) }
                )
            }
        }
    }

    override fun onMethodCall(call: MethodCall, result: Result) {
        when (call.method) {
            "vpnProtectionState" -> result.success(
                GlobalState.getCurrentVPNPlugin()?.protectionState() ?: "unknown"
            )
            "sealSecret" -> {
                val value = call.arguments as? String
                if (value == null) result.success(null) else replySecret(result) { sealSecret(value) }
            }
            "openSecret" -> {
                val value = call.arguments as? String
                if (value == null) result.success(null) else replySecret(result) { openSecret(value) }
            }
            "forgetSecret" -> replySecret(result) {
                KeyStore.getInstance("AndroidKeyStore").apply { load(null) }.deleteEntry(SECRET_ALIAS)
                null
            }
            "needsWifiLogin" -> result.success(needsWifiLogin())
            "openWifiSettings" -> result.success(openNetworkSettings(true))
            "openVpnSettings" -> result.success(openNetworkSettings(false))
            "moveTaskToBack" -> {
                activityRef?.get()?.moveTaskToBack(true)
                result.success(true)
            }

            "updateExcludeFromRecents" -> {
                val value = call.argument<Boolean>("value")
                updateExcludeFromRecents(value)
                result.success(true)
            }


            "getPackages" -> {
                scope.launch {
                    result.success(getPackagesToJson())
                }
            }

            "getChinaPackageNames" -> {
                scope.launch {
                    result.success(getChinaPackageNames())
                }
            }

            "getPackageIcon" -> {
                scope.launch {
                    val packageName = call.argument<String>("packageName")
                    if (packageName == null) {
                        result.success(null)
                        return@launch
                    }
                    val packageIcon = getPackageIcon(packageName)
                    packageIcon.let {
                        if (it != null) {
                            result.success(it)
                            return@launch
                        }
                        if (iconMap["default"] == null) {
                            iconMap["default"] =
                                FlClashApplication.getAppContext().packageManager?.defaultActivityIcon?.getBase64()
                        }
                        result.success(iconMap["default"])
                        return@launch
                    }
                }
            }

            "tip" -> {
                val message = call.argument<String>("message")
                tip(message)
                result.success(true)
            }

            "openFile" -> {
                val path = call.argument<String>("path")!!
                openFile(path)
                result.success(true)
            }

            "getSigningCertSha256" -> {
                result.success(getInstalledSigningCertSha256())
            }

            "verifyAndInstallApk" -> {
                val apkPath = call.argument<String>("apkPath") ?: ""
                val expectedCertSha256 = call.argument<String>("expectedCertSha256")
                val checkOnly = call.argument<Boolean>("checkOnly") ?: true
                val targetBuild = call.argument<Number>("targetBuildNumber")?.toLong() ?: 0L
                scope.launch(Dispatchers.Main) {
                    try {
                        result.success(verifyAndInstallApk(apkPath, expectedCertSha256, checkOnly, targetBuild))
                    } catch (_: Exception) {
                        result.error("APK_CHECK_FAILED", "无法校验安装包", null)
                    }
                }
            }

            else -> {
                result.notImplemented()
            }
        }
    }

    private fun sha256Hex(bytes: ByteArray): String {
        val digest = MessageDigest.getInstance("SHA-256").digest(bytes)
        return digest.joinToString("") { "%02x".format(it) }
    }

    @Suppress("DEPRECATION")
    private fun extractPrimaryCertSha256(pkgInfo: android.content.pm.PackageInfo?): String? {
        if (pkgInfo == null) return null
        val signers = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            pkgInfo.signingInfo?.apkContentsSigners
        } else {
            pkgInfo.signatures
        }
        val first = signers?.singleOrNull() ?: return null
        return sha256Hex(first.toByteArray()).lowercase()
    }

    @Suppress("DEPRECATION")
    private fun getInstalledSigningCertSha256(): String? {
        val context = FlClashApplication.getAppContext()
        val pm = context.packageManager
        val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            PackageManager.GET_SIGNING_CERTIFICATES
        } else {
            PackageManager.GET_SIGNATURES
        }
        val pkgInfo = pm.getPackageInfo(context.packageName, flags)
        return extractPrimaryCertSha256(pkgInfo)
    }

    @Suppress("DEPRECATION")
    private suspend fun verifyAndInstallApk(
        apkPath: String, expectedCertSha256: String?, checkOnly: Boolean, targetBuild: Long
    ): Map<String, Any> {
        val context = FlClashApplication.getAppContext()
        val pm = context.packageManager
        val apkFile = File(apkPath).canonicalFile
        val updatesDir = File(context.filesDir, "updates").canonicalFile
        if (!apkFile.isFile || !apkFile.startsWith(updatesDir) || !apkFile.extension.equals("apk", true)) {
            return mapOf(
                "accepted" to false,
                "code" to "APK_MISSING",
                "message" to "安装包文件不存在"
            )
        }

        val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            PackageManager.GET_SIGNING_CERTIFICATES
        } else {
            PackageManager.GET_SIGNATURES
        }

        val archiveInfo = withContext(Dispatchers.IO) {
            pm.getPackageArchiveInfo(apkFile.absolutePath, flags)
        }
            ?: return mapOf(
                "accepted" to false,
                "code" to "APK_PARSE_FAILED",
                "message" to "无法解析 APK 包信息，已拒绝安装"
            )

        if (archiveInfo.packageName != context.packageName) {
            return mapOf(
                "accepted" to false,
                "code" to "PACKAGE_NAME_MISMATCH",
                "message" to "安装包包名（${archiveInfo.packageName}）与当前应用不一致，已拒绝安装"
            )
        }

        val installedInfo = pm.getPackageInfo(context.packageName, flags)
        val installedCode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            installedInfo.longVersionCode
        } else {
            installedInfo.versionCode.toLong()
        }
        val archiveCode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            archiveInfo.longVersionCode
        } else {
            archiveInfo.versionCode.toLong()
        }
        if (archiveCode <= installedCode) {
            return mapOf(
                "accepted" to false,
                "code" to "DOWNGRADE_REJECTED",
                "message" to "安装包版本号（$archiveCode）不高于当前版本（$installedCode），已拒绝降级安装"
            )
        }

        if (archiveCode != targetBuild) {
            return mapOf(
                "accepted" to false,
                "code" to "APK_BUILD_MISMATCH",
                "message" to "安装包版本号与更新清单不一致，已拒绝安装"
            )
        }
        val installedCert = extractPrimaryCertSha256(installedInfo)
        val archiveCert = extractPrimaryCertSha256(archiveInfo)
        if (installedCert == null || archiveCert == null || installedCert != archiveCert) {
            return mapOf(
                "accepted" to false,
                "code" to "SIGNING_CERT_MISMATCH",
                "message" to "安装包签名证书与当前应用不一致，已拒绝安装"
            )
        }

        if (!expectedCertSha256.isNullOrBlank() &&
            archiveCert != expectedCertSha256.trim().lowercase()
        ) {
            return mapOf(
                "accepted" to false,
                "code" to "MANIFEST_CERT_MISMATCH",
                "message" to "安装包签名证书与安全清单声明不一致，已拒绝安装"
            )
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !pm.canRequestPackageInstalls()) {
            if (checkOnly) {
                runCatching {
                    context.startActivity(
                        Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${context.packageName}"))
                            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    )
                }
            }
            return mapOf(
                "accepted" to false,
                "code" to "INSTALL_PERMISSION_REQUIRED",
                "message" to "请在系统设置中允许安装此来源的应用，返回后重试安装"
            )
        }
        if (checkOnly) {
            return mapOf("accepted" to true, "code" to "APK_VERIFIED", "message" to "安装包校验通过")
        }
        if (GlobalState.runState.value != RunState.STOP) {
            return mapOf(
                "accepted" to false,
                "code" to "VPN_ACTIVE",
                "message" to "VPN 尚未安全断开，请断开后重试"
            )
        }
        return try {
            val contentUri = FileProvider.getUriForFile(
                context,
                "${context.packageName}.fileProvider",
                apkFile
            )
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(contentUri, "application/vnd.android.package-archive")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            val starter = activityRef?.get() ?: context
            starter.startActivity(intent)
            mapOf(
                "accepted" to true,
                "code" to "INSTALL_INTENT_LAUNCHED",
                "message" to "已通过签名与版本校验，正在调起系统安装确认"
            )
        } catch (e: Exception) {
            mapOf(
                "accepted" to false,
                "code" to "INSTALL_INTENT_FAILED",
                "message" to "无法调起系统安装器：${e.message}"
            )
        }
    }

    private fun openFile(path: String) {
        val file = File(path)
        val uri = FileProvider.getUriForFile(
            FlClashApplication.getAppContext(),
            "${FlClashApplication.getAppContext().packageName}.fileProvider",
            file
        )

        val intent = Intent(Intent.ACTION_VIEW).setDataAndType(
            uri,
            "text/plain"
        )

        val flags =
            Intent.FLAG_GRANT_WRITE_URI_PERMISSION or Intent.FLAG_GRANT_READ_URI_PERMISSION

        val resInfoList = FlClashApplication.getAppContext().packageManager.queryIntentActivities(
            intent, PackageManager.MATCH_DEFAULT_ONLY
        )

        for (resolveInfo in resInfoList) {
            val packageName = resolveInfo.activityInfo.packageName
            FlClashApplication.getAppContext().grantUriPermission(
                packageName,
                uri,
                flags
            )
        }

        try {
            activityRef?.get()?.startActivity(intent)
        } catch (e: Exception) {
            println(e)
        }
    }

    private fun updateExcludeFromRecents(value: Boolean?) {
        val am = getSystemService(FlClashApplication.getAppContext(), ActivityManager::class.java)
        val task = am?.appTasks?.firstOrNull {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                it.taskInfo.taskId == activityRef?.get()?.taskId
            } else {
                it.taskInfo.id == activityRef?.get()?.taskId
            }
        }

        when (value) {
            true -> task?.setExcludeFromRecents(value)
            false -> task?.setExcludeFromRecents(value)
            null -> task?.setExcludeFromRecents(false)
        }
    }

    private suspend fun getPackageIcon(packageName: String): String? {
        val packageManager = FlClashApplication.getAppContext().packageManager
        if (iconMap[packageName] == null) {
            iconMap[packageName] = try {
                packageManager?.getApplicationIcon(packageName)?.getBase64()
            } catch (_: Exception) {
                null
            }

        }
        return iconMap[packageName]
    }

    private fun getPackages(): List<Package> {
        val packageManager = FlClashApplication.getAppContext().packageManager
        if (packages.isNotEmpty()) return packages
        packageManager?.getInstalledPackages(PackageManager.GET_META_DATA or PackageManager.GET_PERMISSIONS)
            ?.filter {
                it.packageName != FlClashApplication.getAppContext().packageName || it.packageName == "android"

            }?.map {
                Package(
                    packageName = it.packageName,
                    label = it.applicationInfo?.loadLabel(packageManager).toString(),
                    system = (it.applicationInfo?.flags?.and(ApplicationInfo.FLAG_SYSTEM)) == 1,
                    lastUpdateTime = it.lastUpdateTime,
                    internet = it.requestedPermissions?.contains(Manifest.permission.INTERNET) == true
                )
            }?.let { packages.addAll(it) }
        return packages
    }

    private suspend fun getPackagesToJson(): String {
        return withContext(Dispatchers.Default) {
            Gson().toJson(getPackages())
        }
    }

    private suspend fun getChinaPackageNames(): String {
        return withContext(Dispatchers.Default) {
            val packages: List<String> =
                getPackages().map { it.packageName }.filter { isChinaPackage(it) }
            Gson().toJson(packages)
        }
    }

    fun requestVpnPermission(callBack: (Boolean) -> Unit) {
        val intent = VpnService.prepare(FlClashApplication.getAppContext())
        if (intent == null) return callBack(true)
        val activity = activityRef?.get() ?: return callBack(false)
        vpnCallBack = callBack
        activity.startActivityForResult(intent, VPN_PERMISSION_REQUEST_CODE)
    }

    fun requestNotificationsPermission() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val permission = ContextCompat.checkSelfPermission(
                FlClashApplication.getAppContext(),
                Manifest.permission.POST_NOTIFICATIONS
            )
            if (permission != PackageManager.PERMISSION_GRANTED) {
                if (isBlockNotification) return
                if (activityRef?.get() == null) return
                activityRef?.get()?.let {
                    ActivityCompat.requestPermissions(
                        it,
                        arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                        NOTIFICATION_PERMISSION_REQUEST_CODE
                    )
                    return
                }
            }
        }
    }

    suspend fun getText(text: String): String? {
        return withContext(Dispatchers.Default) {
            channel.awaitResult<String>("getText", text)
        }
    }

    private fun isChinaPackage(packageName: String): Boolean {
        val packageManager = FlClashApplication.getAppContext().packageManager ?: return false
        skipPrefixList.forEach {
            if (packageName == it || packageName.startsWith("$it.")) return false
        }
        val packageManagerFlags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            PackageManager.MATCH_UNINSTALLED_PACKAGES or PackageManager.GET_ACTIVITIES or PackageManager.GET_SERVICES or PackageManager.GET_RECEIVERS or PackageManager.GET_PROVIDERS
        } else {
            @Suppress("DEPRECATION")
            PackageManager.GET_UNINSTALLED_PACKAGES or PackageManager.GET_ACTIVITIES or PackageManager.GET_SERVICES or PackageManager.GET_RECEIVERS or PackageManager.GET_PROVIDERS
        }
        if (packageName.matches(chinaAppRegex)) {
            return true
        }
        try {
            val packageInfo = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                packageManager.getPackageInfo(
                    packageName,
                    PackageManager.PackageInfoFlags.of(packageManagerFlags.toLong())
                )
            } else {
                packageManager.getPackageInfo(
                    packageName, packageManagerFlags
                )
            }
            mutableListOf<ComponentInfo>().apply {
                packageInfo.services?.let { addAll(it) }
                packageInfo.activities?.let { addAll(it) }
                packageInfo.receivers?.let { addAll(it) }
                packageInfo.providers?.let { addAll(it) }
            }.forEach {
                if (it.name.matches(chinaAppRegex)) return true
            }
            packageInfo.applicationInfo?.publicSourceDir?.let {
                ZipFile(File(it)).use {
                    for (packageEntry in it.entries()) {
                        if (packageEntry.name.startsWith("firebase-")) return false
                    }
                    for (packageEntry in it.entries()) {
                        if (!(packageEntry.name.startsWith("classes") && packageEntry.name.endsWith(
                                ".dex"
                            ))
                        ) {
                            continue
                        }
                        if (packageEntry.size > 15000000) {
                            return true
                        }
                        val input = it.getInputStream(packageEntry).buffered()
                        val dexFile = try {
                            DexBackedDexFile.fromInputStream(null, input)
                        } catch (e: Exception) {
                            return false
                        }
                        for (clazz in dexFile.classes) {
                            val clazzName =
                                clazz.type.substring(1, clazz.type.length - 1).replace("/", ".")
                                    .replace("$", ".")
                            if (clazzName.matches(chinaAppRegex)) return true
                        }
                    }
                }
            }
        } catch (_: Exception) {
            return false
        }
        return false
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activityRef = WeakReference(binding.activity)
        binding.addActivityResultListener(::onActivityResult)
        binding.addRequestPermissionsResultListener(::onRequestPermissionsResultListener)
    }

    override fun onDetachedFromActivityForConfigChanges() {
        activityRef = null
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        onAttachedToActivity(binding)
    }

    override fun onDetachedFromActivity() {
        vpnCallBack?.invoke(false)
        vpnCallBack = null
        channel.invokeMethod("exit", null)
        activityRef = null
    }

    private fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode == VPN_PERMISSION_REQUEST_CODE) {
            val granted = resultCode == FlutterActivity.RESULT_OK
            val callback = vpnCallBack
            vpnCallBack = null
            if (granted) GlobalState.initServiceEngine()
            callback?.invoke(granted)
        }
        return true
    }

    private fun onRequestPermissionsResultListener(
        requestCode: Int,
        permissions: Array<String>,
        grantResults: IntArray
    ): Boolean {
        if (requestCode == NOTIFICATION_PERMISSION_REQUEST_CODE) {
            isBlockNotification = true
        }
        return true
    }
}
