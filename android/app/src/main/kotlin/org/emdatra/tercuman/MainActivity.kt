package org.emdatra.tercuman

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import org.emdatra.tercuman.ui.nav.AppNav

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        // The app draws under the system bars; each screen pads its content by the safe-drawing insets and sets
        // the colour of the bar icons for what it draws under them (SystemBarIcons, ruling A62).
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)
        val container = (application as TercumanApp).container
        setContent { AppNav(container) }
    }
}
