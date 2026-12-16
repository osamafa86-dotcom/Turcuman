package org.emdatra.tercuman

import android.app.Application

/** Makes the app's object graph once per process. */
class TercumanApp : Application() {
    lateinit var container: AppContainer
        private set

    override fun onCreate() {
        super.onCreate()
        container = AppContainer(this)
    }
}
