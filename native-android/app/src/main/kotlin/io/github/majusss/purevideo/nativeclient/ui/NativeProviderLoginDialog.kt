package io.github.majusss.purevideo.nativeclient.ui

import android.graphics.Color as AndroidColor
import android.webkit.CookieManager
import android.webkit.WebChromeClient
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.weight
import androidx.compose.material3.Button
import androidx.compose.material3.Dialog
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.window.DialogProperties
import io.github.majusss.purevideo.nativeclient.data.AccountStore

@Composable
fun NativeProviderLoginDialog(
    providerId: String,
    accountStore: AccountStore,
    onSaved: () -> Unit,
    onDismiss: () -> Unit,
) {
    val provider = providerSettings(providerId)
    var webView by remember(providerId) { mutableStateOf<WebView?>(null) }
    var loginLabel by remember(providerId) { mutableStateOf("") }
    var message by remember(providerId) { mutableStateOf<String?>(null) }

    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(usePlatformDefaultWidth = false),
    ) {
        Surface(
            modifier = Modifier.fillMaxWidth().heightIn(max = 780.dp).padding(20.dp),
            color = Color(0xFF151923),
            shape = androidx.compose.foundation.shape.RoundedCornerShape(18.dp),
        ) {
            Column(modifier = Modifier.fillMaxSize().padding(18.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text("Zaloguj do ${provider.name}", color = Color.White, fontSize = 20.sp)
                Text(
                    "Zaloguj się na stronie w oknie poniżej, rozwiąż ewentualną CAPTCHA i zapisz ciasteczka sesji. Hasło pozostaje w WebView.",
                    color = Color(0xFFB9C0CE),
                    fontSize = 13.sp,
                )
                OutlinedTextField(
                    value = loginLabel,
                    onValueChange = { loginLabel = it },
                    modifier = Modifier.fillMaxWidth(),
                    singleLine = true,
                    label = { Text("Nazwa konta lub e-mail (opcjonalnie)") },
                )
                AndroidView(
                    modifier = Modifier.fillMaxWidth().weight(1f),
                    factory = { viewContext ->
                        WebView(viewContext).apply {
                            setBackgroundColor(AndroidColor.WHITE)
                            settings.javaScriptEnabled = true
                            settings.domStorageEnabled = true
                            settings.mixedContentMode = WebSettings.MIXED_CONTENT_COMPATIBILITY_MODE
                            settings.javaScriptCanOpenWindowsAutomatically = false
                            CookieManager.getInstance().setAcceptCookie(true)
                            CookieManager.getInstance().setAcceptThirdPartyCookies(this, true)
                            webViewClient = WebViewClient()
                            webChromeClient = WebChromeClient()
                            loadUrl(provider.loginUrl)
                            webView = this
                        }
                    },
                )
                if (message != null) Text(message.orEmpty(), color = Color(0xFFFFB4AB), fontSize = 12.sp)
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(10.dp, Alignment.End),
                ) {
                    TextButton(onClick = onDismiss) { Text("Anuluj") }
                    Button(onClick = {
                        CookieManager.getInstance().flush()
                        val cookies = CookieManager.getInstance().getCookie(provider.baseUrl).orEmpty()
                        if (cookies.isBlank()) {
                            message = "Nie znaleziono ciasteczek. Zaloguj się na stronie i spróbuj ponownie."
                        } else {
                            runCatching { accountStore.save(providerId, loginLabel, cookies) }
                                .onSuccess { onSaved() }
                                .onFailure { message = it.message ?: "Nie udało się zapisać sesji." }
                        }
                    }) { Text("Zapisz sesję") }
                }
            }
        }
    }

    DisposableEffect(webView, providerId) {
        onDispose {
            webView?.stopLoading()
            webView?.loadUrl("about:blank")
            webView?.destroy()
        }
    }
}

private data class ProviderLoginSettings(val name: String, val baseUrl: String, val loginUrl: String)

private fun providerSettings(providerId: String): ProviderLoginSettings = when (providerId) {
    "obejrzyjto" -> ProviderLoginSettings("Obejrzyj.to", "https://obejrzyj.to", "https://obejrzyj.to/auth/login")
    "ekino" -> ProviderLoginSettings("Ekino.ws", "https://ekino.ws", "https://ekino.ws/login")
    else -> ProviderLoginSettings("Filman.cc", "https://filman.cc", "https://filman.cc/logowanie")
}
