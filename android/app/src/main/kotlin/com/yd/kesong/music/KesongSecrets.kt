package com.yd.kesong.music

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * 插件安全存储通道（com.yd.kesong.music/secrets）：Android Keystore AES-GCM 加密后写 SharedPreferences。
 * 命名空间与槽位拼成偏好键；卸载/清数据可按命名空间整体清理。
 */
class KesongSecrets(context: Context, messenger: BinaryMessenger) {
    private val appContext = context.applicationContext
    private val channel = MethodChannel(messenger, "com.yd.kesong.music/secrets")
    private val prefs = appContext.getSharedPreferences("kesong_plugin_secrets", Context.MODE_PRIVATE)

    init {
        channel.setMethodCallHandler { call, result -> handle(call, result) }
    }

    private fun prefsKey(namespace: String, slot: String): String = "$namespace|$slot"

    private fun key(): SecretKey {
        val ks = KeyStore.getInstance("AndroidKeyStore")
        ks.load(null)
        val existing = ks.getEntry(ALIAS, null) as? KeyStore.SecretKeyEntry
        if (existing != null) return existing.secretKey
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        generator.init(
            KeyGenParameterSpec.Builder(
                ALIAS,
                KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
            )
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setRandomizedEncryptionRequired(true)
                .build(),
        )
        return generator.generateKey()
    }

    private fun encrypt(plain: String): String {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, key())
        val iv = cipher.iv
        val ct = cipher.doFinal(plain.toByteArray(Charsets.UTF_8))
        return Base64.encodeToString(iv + ct, Base64.NO_WRAP)
    }

    private fun decrypt(token: String): String? {
        val bytes = Base64.decode(token, Base64.NO_WRAP)
        if (bytes.size <= IV_BYTES) return null
        val iv = bytes.copyOfRange(0, IV_BYTES)
        val ct = bytes.copyOfRange(IV_BYTES, bytes.size)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, iv))
        return String(cipher.doFinal(ct), Charsets.UTF_8)
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        val namespace = call.argument<String>("namespace")
        if (namespace.isNullOrEmpty()) {
            result.error("invalid-argument", "缺少命名空间", null)
            return
        }
        try {
            when (call.method) {
                "get" -> {
                    val slot = call.argument<String>("slot")
                    if (slot.isNullOrEmpty()) {
                        result.error("invalid-argument", "缺少槽位名", null)
                        return
                    }
                    val token = prefs.getString(prefsKey(namespace, slot), null)
                    result.success(if (token == null) null else decrypt(token))
                }
                "set" -> {
                    val slot = call.argument<String>("slot")
                    val value = call.argument<String>("value")
                    if (slot.isNullOrEmpty() || value == null) {
                        result.error("invalid-argument", "缺少槽位名或值", null)
                        return
                    }
                    prefs.edit().putString(prefsKey(namespace, slot), encrypt(value)).apply()
                    result.success(null)
                }
                "remove" -> {
                    val slot = call.argument<String>("slot")
                    if (slot.isNullOrEmpty()) {
                        result.error("invalid-argument", "缺少槽位名", null)
                        return
                    }
                    prefs.edit().remove(prefsKey(namespace, slot)).apply()
                    result.success(null)
                }
                "clearNamespace" -> {
                    val prefix = "$namespace|"
                    val editor = prefs.edit()
                    for (key in prefs.all.keys) {
                        if (key.startsWith(prefix)) editor.remove(key)
                    }
                    editor.apply()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        } catch (t: Throwable) {
            result.error("keystore", "安全存储操作失败：${t.message}", null)
        }
    }

    companion object {
        private const val ALIAS = "kesong_plugin_secrets_key"
        private const val IV_BYTES = 12
    }
}
