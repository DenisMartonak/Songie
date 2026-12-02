package com.songies.songies.wear

import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.os.SystemClock
import android.util.Log
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.concurrent.futures.await
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleStartEffect
import androidx.lifecycle.lifecycleScope
import androidx.wear.remote.interactions.RemoteActivityHelper
import kotlinx.coroutines.launch

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val remote = Remote(
            link = DataLayerPhoneLink(applicationContext),
            scope = lifecycleScope,
            clock = SystemClock::elapsedRealtime,
        )
        setContent {
            // Follows the phone only while on the screen.
            LifecycleStartEffect(remote) {
                remote.start()
                onStopOrDispose { remote.stop() }
            }
            WatchApp(remote, openOnPhone = ::openOnPhone)
        }
    }

    private fun openOnPhone() {
        if (!lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)) return
        lifecycleScope.launch {
            try {
                RemoteActivityHelper(this@MainActivity).startRemoteActivity(
                    Intent(Intent.ACTION_VIEW)
                        .addCategory(Intent.CATEGORY_BROWSABLE)
                        .setData(Uri.parse("songies://open/home")),
                ).await()
            } catch (e: Exception) {
                Log.w("Songies", "Opening the phone app failed", e)
            }
        }
    }
}
