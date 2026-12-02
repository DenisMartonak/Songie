package com.songies.songies.wear

import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

/** The messages with the phone; its side is lib/watch/watch_host.dart. */
const val PROTOCOL = 1

const val FOLDER_PLAYLISTS = "playlists"
const val FOLDER_RECENT = "recent-songs"

/** What plays on the phone, as of [at] (this watch's clock, ms). */
data class Playback(
    val loaded: Boolean,
    val title: String,
    val artist: String,
    val playing: Boolean,
    val buffering: Boolean,
    val positionMs: Long,
    val durationMs: Long,
    val speed: Double,
    val at: Long,
) {
    /** How far the song is at [now], from 0 to 1; 0 without a known length. */
    fun progress(now: Long): Float {
        if (durationMs <= 0) return 0f
        val ran = if (playing && !buffering) ((now - at) * speed).toLong() else 0
        return ((positionMs + ran).toFloat() / durationMs).coerceIn(0f, 1f)
    }
}

/** Something in a list: a [folder] to open, or something to play. */
data class Item(
    val id: String,
    val title: String,
    val detail: String,
    val folder: Boolean,
)

sealed interface FromPhone {
    data class State(val playback: Playback) : FromPhone
    data class Page(val re: Int, val offset: Int, val total: Int, val items: List<Item>) : FromPhone
    data class Failed(val re: Int) : FromPhone
    data class Played(val re: Int, val ok: Boolean) : FromPhone

    /** Songies isn't running on the phone. */
    data object Closed : FromPhone
}

/** Null for anything malformed, unknown or of another version. */
fun decode(text: String, now: Long): FromPhone? = try {
    val j = JSONObject(text)
    if (j.optInt("v") != PROTOCOL) {
        null
    } else {
        when (j.optString("type")) {
            "state" -> FromPhone.State(
                Playback(
                    loaded = j.getBoolean("loaded"),
                    title = j.getString("title"),
                    artist = j.getString("artist"),
                    playing = j.getBoolean("playing"),
                    buffering = j.getBoolean("buffering"),
                    positionMs = j.getLong("pos"),
                    durationMs = j.getLong("dur"),
                    speed = j.optDouble("speed", 1.0),
                    at = now,
                ),
            )
            "list" -> FromPhone.Page(
                re = j.getInt("re"),
                offset = j.getInt("offset"),
                total = j.getInt("total"),
                items = items(j.getJSONArray("items")),
            )
            "error" -> FromPhone.Failed(j.getInt("re"))
            "played" -> FromPhone.Played(j.getInt("re"), j.getBoolean("ok"))
            "closed" -> FromPhone.Closed
            else -> null
        }
    }
} catch (_: JSONException) {
    null
}

private fun items(a: JSONArray) = List(a.length()) { i ->
    val o = a.getJSONObject(i)
    Item(
        id = o.getString("id"),
        title = o.getString("title"),
        detail = o.optString("detail"),
        folder = o.optBoolean("folder"),
    )
}

/** A message to the phone. */
fun encode(op: String, vararg args: Pair<String, Any>): String =
    JSONObject().put("v", PROTOCOL).put("op", op)
        .apply { for ((k, v) in args) put(k, v) }
        .toString()
