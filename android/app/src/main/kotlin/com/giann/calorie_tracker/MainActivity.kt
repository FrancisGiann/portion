package com.giann.calorie_tracker

import android.content.Intent
import android.os.Bundle
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

class MainActivity : FlutterActivity() {
    private var navigation: MethodChannel? = null
    private var pendingSearch = false
    private var scanResult: MethodChannel.Result? = null
    private val alias = "calorie_tracker_usda_key"
    private val securePrefs get() = getSharedPreferences("EncryptedSettings", MODE_PRIVATE)

    override fun onCreate(savedInstanceState: Bundle?) {
        pendingSearch = intent?.data?.toString() == "calorietracker://search"
        super.onCreate(savedInstanceState)
    }

    private fun secret(): SecretKey {
        val keys = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        val existing = keys.getKey(alias, null) as? SecretKey
        if (existing != null) return existing
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        generator.init(KeyGenParameterSpec.Builder(alias,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build())
        return generator.generateKey()
    }

    private fun putKey(value: String) {
        require(value.length <= 512)
        if (value.isEmpty()) { securePrefs.edit().remove("key").commit(); return }
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, secret())
        val data = cipher.doFinal(value.toByteArray(Charsets.UTF_8))
        val encoded = Base64.encodeToString(cipher.iv, Base64.NO_WRAP) + ":" +
            Base64.encodeToString(data, Base64.NO_WRAP)
        check(securePrefs.edit().putString("key", encoded).commit())
    }

    private fun getKey(): String {
        val saved = securePrefs.getString("key", null) ?: return "DEMO_KEY"
        val parts = saved.split(":")
        require(parts.size == 2)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, secret(), GCMParameterSpec(128, Base64.decode(parts[0], Base64.NO_WRAP)))
        return String(cipher.doFinal(Base64.decode(parts[1], Base64.NO_WRAP)), Charsets.UTF_8)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        MethodChannel(messenger, "com.giann.calorie_tracker/barcode").setMethodCallHandler { call, result ->
            if (call.method != "scan") {
                result.notImplemented()
            } else if (scanResult != null) {
                result.error("SCAN_BUSY", "A scan is already active", null)
            } else {
                try {
                    scanResult = result
                    @Suppress("DEPRECATION")
                    startActivityForResult(Intent(this, BarcodeScannerActivity::class.java), 7123)
                } catch (_: Exception) {
                    scanResult = null
                    result.success(mapOf("status" to "unavailable"))
                }
            }
        }
        navigation = MethodChannel(messenger, "com.giann.calorie_tracker/navigation").also { channel ->
            channel.setMethodCallHandler { call, result ->
                if (call.method == "takeSearch") {
                    val value = pendingSearch
                    pendingSearch = false
                    result.success(value)
                } else result.notImplemented()
            }
        }
        MethodChannel(messenger, "com.giann.calorie_tracker/secure").setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "getKey" -> result.success(getKey())
                    "setKey" -> { putKey(call.arguments as? String ?: ""); result.success(null) }
                    else -> result.notImplemented()
                }
            } catch (_: Exception) { result.error("KEY_STORAGE", "Secure key storage unavailable", null) }
        }
        MethodChannel(messenger, "com.giann.calorie_tracker/widgets").setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "revision" -> result.success(TrackerWidget.revision(this))
                    "publish" -> result.success(TrackerWidget.publish(this, call.arguments as String))
                    "list" -> result.success(TrackerWidget.ids(this).map { TrackerWidget.settings(this, it) })
                    "defaults" -> result.success(TrackerWidget.settings(this, 0))
                    "configure" -> {
                        val args = call.arguments as Map<*, *>
                        TrackerWidget.configure(this, (args["id"] as Number).toInt(), args["follow"] as Boolean,
                            args["layout"] as String, args["style"] as String)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (_: Exception) { result.error("WIDGET", "Widget settings unavailable", null) }
        }
    }

    @Deprecated("Android activity result bridge")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == 7123) {
            val result = scanResult
            scanResult = null
            result?.success(mapOf(
                "status" to (data?.getStringExtra("status") ?: "cancelled"),
                "code" to data?.getStringExtra("code")
            ))
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        if (intent.data?.toString() == "calorietracker://search") {
            pendingSearch = true
            navigation?.invokeMethod("search", null)
        }
    }
}
