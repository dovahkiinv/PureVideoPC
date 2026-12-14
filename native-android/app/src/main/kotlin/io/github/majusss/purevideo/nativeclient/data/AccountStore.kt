package io.github.majusss.purevideo.nativeclient.data

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import org.json.JSONObject
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** AES-GCM encrypted-at-rest storage for provider session cookies and sync tokens. */
class SecureValueStore(context: Context) {
    private val preferences = context.applicationContext
        .getSharedPreferences("purevideo_native_secure", Context.MODE_PRIVATE)
    private val lock = Any()

    fun get(key: String): String? = synchronized(lock) {
        val packed = preferences.getString(key, null) ?: return@synchronized null
        runCatching {
            val pieces = packed.split(':', limit = 2)
            require(pieces.size == 2)
            val iv = Base64.decode(pieces[0], Base64.NO_WRAP)
            val ciphertext = Base64.decode(pieces[1], Base64.NO_WRAP)
            val cipher = Cipher.getInstance(TRANSFORMATION)
            cipher.init(Cipher.DECRYPT_MODE, secretKey(), GCMParameterSpec(128, iv))
            String(cipher.doFinal(ciphertext), Charsets.UTF_8)
        }.getOrNull()
    }

    fun put(key: String, value: String) = synchronized(lock) {
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, secretKey())
        val encrypted = cipher.doFinal(value.toByteArray(Charsets.UTF_8))
        val packed = Base64.encodeToString(cipher.iv, Base64.NO_WRAP) + ":" +
            Base64.encodeToString(encrypted, Base64.NO_WRAP)
        check(preferences.edit().putString(key, packed).commit())
    }

    fun remove(key: String) = synchronized(lock) {
        preferences.edit().remove(key).apply()
    }

    private fun secretKey(): SecretKey {
        val keyStore = KeyStore.getInstance(ANDROID_KEY_STORE).apply { load(null) }
        val existing = keyStore.getKey(KEY_ALIAS, null) as? SecretKey
        if (existing != null) return existing

        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, ANDROID_KEY_STORE)
        generator.init(
            KeyGenParameterSpec.Builder(
                KEY_ALIAS,
                KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
            )
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setRandomizedEncryptionRequired(true)
                .setKeySize(256)
                .build(),
        )
        return generator.generateKey()
    }

    private companion object {
        const val ANDROID_KEY_STORE = "AndroidKeyStore"
        const val KEY_ALIAS = "purevideo_native_secure_store_v1"
        const val TRANSFORMATION = "AES/GCM/NoPadding"
    }
}

data class ProviderAccount(
    val providerId: String,
    val login: String,
    val cookies: Map<String, String>,
) {
    val cookieHeader: String
        get() = cookies.entries.joinToString("; ") { (name, value) -> "$name=$value" }

    fun toJson(): JSONObject = JSONObject().apply {
        put("providerId", providerId)
        put("login", login)
        put("cookies", JSONObject(cookies))
    }

    companion object {
        fun fromJson(raw: String): ProviderAccount? = runCatching {
            val json = JSONObject(raw)
            val cookiesJson = json.optJSONObject("cookies") ?: JSONObject()
            val cookies = buildMap {
                val keys = cookiesJson.keys()
                while (keys.hasNext()) {
                    val key = keys.next().trim()
                    val value = cookiesJson.optString(key).trim()
                    if (key.isNotEmpty() && value.isNotEmpty() && value != "deleted") {
                        put(key, value)
                    }
                }
            }
            ProviderAccount(
                providerId = json.optString("providerId"),
                login = json.optString("login", "Gość"),
                cookies = cookies,
            )
        }.getOrNull()
    }
}

class AccountStore(context: Context) {
    private val secure = SecureValueStore(context)

    fun get(providerId: String): ProviderAccount? =
        secure.get(accountKey(providerId))?.let(ProviderAccount::fromJson)

    fun cookieHeader(providerId: String): String? =
        get(providerId)?.cookieHeader?.takeIf(String::isNotBlank)

    fun save(providerId: String, login: String, cookieHeader: String) {
        val cookies = linkedMapOf<String, String>()
        cookieHeader.split(';').forEach { part ->
            val separator = part.indexOf('=')
            if (separator <= 0) return@forEach
            val name = part.substring(0, separator).trim()
            val value = part.substring(separator + 1).trim()
            if (name.isNotEmpty() && value.isNotEmpty() && value != "deleted") {
                cookies[name] = value
            }
        }
        require(cookies.isNotEmpty()) { "Nie znaleziono ciasteczek sesji." }
        secure.put(accountKey(providerId), ProviderAccount(providerId, login.trim().ifBlank { "Konto" }, cookies).toJson().toString())
    }

    fun saveRawAccount(account: ProviderAccount) {
        secure.put(accountKey(account.providerId), account.toJson().toString())
    }

    fun signOut(providerId: String) {
        secure.remove(accountKey(providerId))
    }

    private fun accountKey(providerId: String) = "provider_account_${providerId.lowercase()}"
}
