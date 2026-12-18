package com.follow.clash.plugins

import android.Manifest
import android.app.Activity
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.net.wifi.WifiManager
import android.os.Build
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.MethodChannel.Result
import java.security.MessageDigest
import java.util.UUID

/** The only network identifier returned to Flutter is a salted local digest. */
internal class WifiTrust {
    private var pending: Result? = null

    fun request(a: Activity?, result: Result) {
        if (a == null || pending != null || Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            result.success(false)
            return
        }
        if (granted(a)) {
            result.success(true)
            return
        }
        pending = result
        try {
            ActivityCompat.requestPermissions(a, arrayOf(
                Manifest.permission.ACCESS_COARSE_LOCATION,
                Manifest.permission.ACCESS_FINE_LOCATION
            ), 1003)
        } catch (_: Exception) {
            finish(null)
        }
    }

    fun finish(a: Activity?) {
        pending?.success(a != null && granted(a))
        pending = null
    }

    private fun granted(a: Activity) =
        ContextCompat.checkSelfPermission(a, Manifest.permission.ACCESS_FINE_LOCATION) ==
            PackageManager.PERMISSION_GRANTED

    @Suppress("DEPRECATION")
    fun identify(a: Activity?): String? {
        if (a == null || Build.VERSION.SDK_INT < Build.VERSION_CODES.Q || !granted(a)) return null
        return runCatching {
            val cm = a.getSystemService(ConnectivityManager::class.java) ?: return null
            val caps = cm.getNetworkCapabilities(cm.activeNetwork) ?: return null
            if (!caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
                caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) ||
                caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_CAPTIVE_PORTAL) ||
                !caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)) return null
            val wifi = a.applicationContext.getSystemService(WifiManager::class.java) ?: return null
            val info = wifi.connectionInfo ?: return null
            val ssid = info.ssid ?: return null
            val bssid = info.bssid ?: return null
            if (ssid.isBlank() || ssid == WifiManager.UNKNOWN_SSID ||
                !Regex("[0-9a-fA-F]{2}(:[0-9a-fA-F]{2}){5}").matches(bssid) ||
                bssid == "02:00:00:00:00:00" || bssid == "00:00:00:00:00:00") return null
            val prefs = a.getSharedPreferences("network-pairing", 0)
            val salt = prefs.getString("salt", null) ?: UUID.randomUUID().toString().also {
                if (!prefs.edit().putString("salt", it).commit()) return null
            }
            MessageDigest.getInstance("SHA-256")
                .digest((salt + ":" + ssid + ":" + bssid).toByteArray())
                .joinToString("") { "%02x".format(it) }
        }.getOrNull()
    }
}
