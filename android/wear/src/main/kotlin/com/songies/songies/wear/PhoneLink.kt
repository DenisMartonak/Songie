package com.songies.songies.wear

import android.content.Context
import com.google.android.gms.common.api.ApiException
import com.google.android.gms.wearable.CapabilityClient
import com.google.android.gms.wearable.MessageClient
import com.google.android.gms.wearable.Wearable
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.tasks.await

/** Carries messages to and from the phone; faked in tests. */
interface PhoneLink {
    val messages: Flow<String>

    /** False when no phone with Songies is in reach. */
    suspend fun send(text: String): Boolean
}

/** [PhoneLink] over the Data Layer; WatchPlugin.kt is the phone's end. */
class DataLayerPhoneLink(context: Context) : PhoneLink {
    private val message = Wearable.getMessageClient(context)
    private val capability = Wearable.getCapabilityClient(context)
    private var node: String? = null

    override val messages: Flow<String> = callbackFlow {
        val listener = MessageClient.OnMessageReceivedListener { e ->
            if (e.path == PATH_TO_WATCH) trySend(String(e.data))
        }
        message.addListener(listener)
        awaitClose { message.removeListener(listener) }
    }

    override suspend fun send(text: String): Boolean {
        // A phone that went out of reach is looked up again, once.
        repeat(2) {
            val to = node ?: findPhone()?.also { node = it } ?: return false
            try {
                message.sendMessage(to, PATH_TO_PHONE, text.toByteArray()).await()
                return true
            } catch (_: ApiException) {
                node = null
            }
        }
        return false
    }

    private suspend fun findPhone(): String? = try {
        val nodes = capability
            .getCapability("songies_phone", CapabilityClient.FILTER_REACHABLE)
            .await().nodes
        (nodes.firstOrNull { it.isNearby } ?: nodes.firstOrNull())?.id
    } catch (_: ApiException) {
        null
    }

    private companion object {
        const val PATH_TO_PHONE = "/songies/phone"
        const val PATH_TO_WATCH = "/songies/watch"
    }
}
