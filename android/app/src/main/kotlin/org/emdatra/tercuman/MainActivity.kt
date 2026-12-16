package org.emdatra.tercuman

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        // The app draws under the system bars; each screen pads its content by the safe-drawing insets.
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)
        setContent { }
    }
}
