package com.songies.songies

import android.content.Context
import android.media.AudioManager
import android.os.Handler
import android.os.Looper
import android.util.Log
import com.google.android.gms.wearable.MessageEvent
import com.google.android.gms.wearable.Wearable
import com.google.android.gms.wearable.WearableListenerService
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

/**
 * `songies/watch` + `songies/watch/events`: messages with the Songies watch
 * app over Wear OS's Data Layer (SON-24). Dart reads and writes them
 * (lib/watch/watch_host.dart); this only carries them, and reads and sets the
 * phone's media volume for them.
 */
class WatchPlugin(
    private val context: Context,
    messenger: BinaryMessenger,
) {
    private var sink: EventChannel.EventSink? = null

    private val audio = context.getSystemService(AudioManager::class.java)

    init {
        MethodChannel(messenger, "songies/watch").setMethodCallHandler { call, result ->
            when (call.method) {
                "send" -> {
                    val node = call.argument<String>("node")
                    val text = call.argument<String>("text")
                    if (node != null && text != null) send(context, node, text)
                    result.success(null)
                }
                "volume" -> result.success(
                    listOf(
                        audio.getStreamVolume(AudioManager.STREAM_MUSIC),
                        audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC),
                    ),
                )
                "setVolume" -> {
                    val level = call.argument<Int>("level")
                    try {
                        // No flags: the phone's volume bar stays away.
                        if (level != null) audio.setStreamVolume(AudioManager.STREAM_MUSIC, level, 0)
                        result.success(null)
                    } catch (e: SecurityException) {
                        // Do not disturb may forbid it.
                        result.error("denied", e.message, null)
                    }
                }
                else -> result.notImplemented()
            }
        }
        EventChannel(messenger, "songies/watch/events").setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(args: Any?, events: EventChannel.EventSink) {
                    sink = events
                    current = this@WatchPlugin
                }

                override fun onCancel(args: Any?) = dispose()
            },
        )
    }

    fun dispose() {
        sink = null
        if (current === this) current = null
    }

    companion object {
        /** To the phone (the watch app's PhoneLink.kt sends here). */
        const val PATH_TO_PHONE = "/songies/phone"
        const val PATH_TO_WATCH = "/songies/watch"

        /** What the watch is told when the app isn't running here. */
        const val CLOSED = """{"v":1,"type":"closed"}"""

        private val main = Handler(Looper.getMainLooper())

        /** The plugin of the running app; main thread only. */
        private var current: WatchPlugin? = null

        fun send(context: Context, node: String, text: String) {
            try {
                Wearable.getMessageClient(context)
                    .sendMessage(node, PATH_TO_WATCH, text.toByteArray())
                    .addOnFailureListener { Log.i("Songies", "watch: not sent: $it") }
            } catch (e: Exception) {
                // No Google Play services.
                Log.i("Songies", "watch: not sent: $e")
            }
        }

        fun received(context: Context, node: String, text: String) = main.post {
            val events = current?.sink
            if (events != null) {
                events.success(mapOf("node" to node, "text" to text))
            } else {
                send(context, node, CLOSED)
            }
        }
    }
}

/**
 * Started by Google Play services for each message from a watch, also when
 * the app isn't running. It never starts the app: the watch then says to open
 * Songies on the phone.
 */
class WatchListenerService : WearableListenerService() {
    override fun onMessageReceived(event: MessageEvent) {
        if (event.path != WatchPlugin.PATH_TO_PHONE) return
        WatchPlugin.received(applicationContext, event.sourceNodeId, String(event.data))
    }
}
