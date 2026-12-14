package io.github.majusss.purevideo.nativeclient

import android.app.UiModeManager
import android.content.Context
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.ui.graphics.Color
import io.github.majusss.purevideo.nativeclient.ui.PureVideoNativeApp

private val accentColor = Color(0xFFE50914)

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val isTelevision = isTelevisionDevice()

        setContent {
            MaterialTheme(
                colorScheme = darkColorScheme(
                    primary = accentColor,
                    secondary = Color(0xFFB1060F),
                    background = Color(0xFF121212),
                    surface = Color(0xFF1A1A20),
                ),
            ) {
                PureVideoNativeApp(isTelevision = isTelevision)
            }
        }
    }

    private fun isTelevisionDevice(): Boolean {
        val uiModeManager = getSystemService(Context.UI_MODE_SERVICE) as? UiModeManager
        val televisionMode = uiModeManager?.currentModeType == Configuration.UI_MODE_TYPE_TELEVISION
        val leanbackAvailable = packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK)
        return televisionMode || leanbackAvailable
    }
}
