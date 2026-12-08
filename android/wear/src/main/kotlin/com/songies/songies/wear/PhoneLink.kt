package com.songies.songies.wear

import android.content.Context
import android.util.Log
import com.google.android.gms.common.api.ApiException
import com.google.android.gms.common.api.CommonStatusCodes
import com.google.android.gms.wearable.CapabilityClient
import com.google.android.gms.wearable.MessageClient
import com.google.android.gms.wearable.Wearable
import kotlin.coroutines.cancellation.CancellationException
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.coroutines.tasks.await

/** Carries messages to and from the phone; faked in tests. */
interface PhoneLink {
    val messages: Flow<String>

    /** False when no phone with Songies is in reach. */
    suspend fun send(text: String): Boolean

    /** Why the last [send] failed, for the screen (SON-63); null after one went. */
    val problem: String?
}

/** [PhoneLink] over the Data Layer; WatchPlugin.kt is the phone's end. */
class DataLayerPhoneLink(context: Context) : PhoneLink {
    private val message = Wearable.getMessageClient(context)
    private val capability = Wearable.getCapabilityClient(context)
    private val nodes = Wearable.getNodeClient(context)
    private var node: String? = null

    override var problem: String? = null
        private set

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
                problem = null
                return true
            } catch (e: Exception) {
                if (e is CancellationException) throw e
                node = null
                fail("Sending to the phone failed: ${describe(e)}", e)
            }
        }
        return false
    }

    private suspend fun findPhone(): String? {
        try {
            val found = capability
                .getCapability(CAPABILITY, CapabilityClient.FILTER_REACHABLE)
                .await().nodes
            val phone = found.firstOrNull { it.isNearby } ?: found.firstOrNull()
            if (phone != null) return phone.id
            // Why not: no phone at all, or a phone without a Songies that
            // the Data Layer pairs with this one (same package and key).
            val connected = nodes.connectedNodes.await()
            fail(
                if (connected.isEmpty()) {
                    "No phone is connected to this watch"
                } else {
                    "${connected.joinToString { it.displayName }} is connected, " +
                        "but no Songies signed with the same key answers on it"
                },
            )
        } catch (e: Exception) {
            if (e is CancellationException) throw e
            fail("Looking for the phone failed: ${describe(e)}", e)
        }
        return null
    }

    private fun fail(why: String, e: Exception? = null) {
        problem = why
        Log.w("Songies", "watch: $why", e)
    }

    private fun describe(e: Exception): String = when (e) {
        is ApiException ->
            "Play services error ${e.statusCode} " +
                "(${CommonStatusCodes.getStatusCodeString(e.statusCode)})"
        else -> e.javaClass.simpleName + (e.message?.let { ": $it" } ?: "")
    }

    private companion object {
        /** wear.xml in the phone app. */
        const val CAPABILITY = "songies_phone"
        const val PATH_TO_PHONE = "/songies/phone"
        const val PATH_TO_WATCH = "/songies/watch"
    }
}
