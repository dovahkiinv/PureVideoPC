package io.github.majusss.purevideo.nativeclient.data

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder

/** Small cancellable-friendly HTTP helper shared by the provider adapters. */
object NativeHttp {
    const val USER_AGENT =
        "Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36"
    private const val CONNECT_TIMEOUT_MS = 12_000
    private const val READ_TIMEOUT_MS = 18_000
    private const val MAX_RESPONSE_BYTES = 12 * 1024 * 1024

    data class Response(
        val statusCode: Int,
        val body: String,
        val headers: Map<String, List<String>>,
        val finalUrl: String,
    )

    class HttpFailure(val statusCode: Int, message: String) : IllegalStateException(message)

    suspend fun get(
        url: String,
        referer: String? = null,
        accept: String = "*/*",
        headers: Map<String, String> = emptyMap(),
        cookieHeader: String? = null,
        allowHttpErrors: Boolean = false,
    ): Response = request(
        method = "GET",
        url = url,
        referer = referer,
        accept = accept,
        headers = headers,
        cookieHeader = cookieHeader,
        allowHttpErrors = allowHttpErrors,
    )

    suspend fun postForm(
        url: String,
        fields: Map<String, String>,
        referer: String? = null,
        headers: Map<String, String> = emptyMap(),
        cookieHeader: String? = null,
        allowHttpErrors: Boolean = false,
    ): Response = request(
        method = "POST",
        url = url,
        referer = referer,
        accept = "text/html,application/xhtml+xml,application/json;q=0.9,*/*;q=0.8",
        headers = headers,
        cookieHeader = cookieHeader,
        body = fields.entries.joinToString("&") { (key, value) ->
            "${encode(key)}=${encode(value)}"
        }.toByteArray(Charsets.UTF_8),
        contentType = "application/x-www-form-urlencoded; charset=UTF-8",
        allowHttpErrors = allowHttpErrors,
    )

    suspend fun getJsonArray(
        url: String,
        referer: String? = null,
        headers: Map<String, String> = emptyMap(),
        cookieHeader: String? = null,
    ): JSONArray = JSONArray(
        get(
            url = url,
            referer = referer,
            accept = "application/json",
            headers = headers,
            cookieHeader = cookieHeader,
        ).body,
    )

    suspend fun getJsonObject(
        url: String,
        referer: String? = null,
        headers: Map<String, String> = emptyMap(),
        cookieHeader: String? = null,
    ): JSONObject = JSONObject(
        get(
            url = url,
            referer = referer,
            accept = "application/json",
            headers = headers,
            cookieHeader = cookieHeader,
        ).body,
    )

    suspend fun postJson(
        url: String,
        value: JSONObject,
        headers: Map<String, String> = emptyMap(),
        allowHttpErrors: Boolean = false,
    ): Response = request(
        method = "POST",
        url = url,
        accept = "application/json",
        headers = headers + ("Content-Type" to "application/json; charset=UTF-8"),
        body = value.toString().toByteArray(Charsets.UTF_8),
        contentType = "application/json; charset=UTF-8",
        allowHttpErrors = allowHttpErrors,
    )

    private suspend fun request(
        method: String,
        url: String,
        referer: String? = null,
        accept: String,
        headers: Map<String, String> = emptyMap(),
        cookieHeader: String? = null,
        body: ByteArray? = null,
        contentType: String? = null,
        allowHttpErrors: Boolean,
    ): Response = withContext(Dispatchers.IO) {
        require(url.startsWith("https://") || url.startsWith("http://")) {
            "Invalid URL"
        }
        val connection = URL(url).openConnection() as HttpURLConnection
        try {
            connection.requestMethod = method
            connection.connectTimeout = CONNECT_TIMEOUT_MS
            connection.readTimeout = READ_TIMEOUT_MS
            connection.instanceFollowRedirects = true
            connection.useCaches = false
            connection.setRequestProperty("User-Agent", USER_AGENT)
            connection.setRequestProperty("Accept", accept)
            connection.setRequestProperty("Accept-Language", "pl-PL,pl;q=0.9,en;q=0.7")
            if (!referer.isNullOrBlank()) connection.setRequestProperty("Referer", referer)
            if (!cookieHeader.isNullOrBlank()) connection.setRequestProperty("Cookie", cookieHeader)
            headers.forEach { (name, value) -> connection.setRequestProperty(name, value) }
            if (body != null) {
                connection.doOutput = true
                if (!contentType.isNullOrBlank()) connection.setRequestProperty("Content-Type", contentType)
                connection.setRequestProperty("Content-Length", body.size.toString())
                connection.outputStream.use { it.write(body) }
            }

            val status = connection.responseCode
            val stream = if (status in 200..299) connection.inputStream else connection.errorStream
            val bytes = stream?.use { input ->
                val output = java.io.ByteArrayOutputStream()
                val buffer = ByteArray(8 * 1024)
                var total = 0
                while (true) {
                    val read = input.read(buffer)
                    if (read < 0) break
                    total += read
                    if (total > MAX_RESPONSE_BYTES) throw IllegalStateException("Response is too large")
                    output.write(buffer, 0, read)
                }
                output.toByteArray()
            } ?: ByteArray(0)
            val response = Response(
                statusCode = status,
                body = String(bytes, Charsets.UTF_8),
                headers = buildMap {
                    connection.headerFields.forEach { (name, values) ->
                        if (name != null && values != null) put(name, values)
                    }
                },
                finalUrl = connection.url.toString(),
            )
            if (!allowHttpErrors && status !in 200..299) {
                throw HttpFailure(status, "HTTP $status while requesting ${URL(url).host}")
            }
            response
        } finally {
            connection.disconnect()
        }
    }

    fun hostOf(url: String): String = runCatching { URL(url).host.removePrefix("www.") }
        .getOrDefault("Wideo")

    fun resolveUrl(baseUrl: String, raw: String): String {
        val value = raw.trim()
        if (value.isEmpty() || value.startsWith("data:") || value.startsWith("javascript:")) return ""
        return runCatching { URL(URL(baseUrl), value).toString() }.getOrDefault("")
    }

    fun encode(value: String): String = URLEncoder.encode(value, Charsets.UTF_8.name())
}
