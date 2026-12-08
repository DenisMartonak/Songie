package com.songies.songies.wear

import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableSharedFlow
import java.util.Base64
import org.json.JSONArray
import org.json.JSONObject

/** A phone that answers as WatchHost does. */
class FakePhone : PhoneLink {
    override val messages = MutableSharedFlow<String>(extraBufferCapacity = 64)
    val ops = mutableListOf<String>()
    var reachable = true
    var running = true
    var answersLists = true
    var loaded = true
    var playing = true
    var title = "Paper Lanterns"
    var artist = "The Invented Band"
    val folders = mutableMapOf<String, List<Item>>()
    /** The song's cover and those this phone has. */
    var art = ""
    val covers = mutableMapOf<String, ByteArray>()
    var volume = 5
    var sendTakesMs = 0L
    val volumesSet = mutableListOf<Int>()
    var plays: (String) -> Boolean = { true }
    override var problem: String? = null

    override suspend fun send(text: String): Boolean {
        if (!reachable) return false
        if (sendTakesMs > 0) delay(sendTakesMs)
        val j = JSONObject(text)
        val op = j.getString("op")
        ops += op
        if (!running) {
            messages.emit("""{"v":1,"type":"closed"}""")
            return true
        }
        when (op) {
            "hello" -> tell()
            "toggle" -> { playing = !playing; tell() }
            "volume" -> { volume = j.getInt("to"); volumesSet += volume }
            "art" -> {
                val jpeg = covers[j.getString("ref")]
                val answer = JSONObject().put("v", 1).put("re", j.getInt("id"))
                if (jpeg == null) {
                    answer.put("type", "error")
                } else {
                    answer.put("type", "art").put("data", Base64.getEncoder().encodeToString(jpeg))
                }
                messages.emit(answer.toString())
            }
            "list" -> if (answersLists) {
                val all = folders[j.getString("parent")].orEmpty()
                val from = j.getInt("offset")
                val items = JSONArray()
                for (i in all.drop(from).take(50)) {
                    items.put(
                        JSONObject().put("id", i.id).put("title", i.title)
                            .put("detail", i.detail).put("folder", i.folder),
                    )
                }
                messages.emit(
                    JSONObject().put("v", 1).put("type", "list").put("re", j.getInt("id"))
                        .put("offset", from).put("total", all.size).put("items", items).toString(),
                )
            }
            "play" -> messages.emit(
                JSONObject().put("v", 1).put("type", "played").put("re", j.getInt("id"))
                    .put("ok", plays(j.getString("item"))).toString(),
            )
        }
        return true
    }

    suspend fun tell() = messages.emit(
        JSONObject().put("v", 1).put("type", "state").put("loaded", loaded)
            .put("title", if (loaded) title else "").put("artist", if (loaded) artist else "")
            .put("playing", playing && loaded).put("buffering", false)
            .put("pos", 70_000).put("dur", if (loaded) 200_000 else 0).put("speed", 1.0)
            .put("vol", volume).put("volMax", 15)
            .apply { if (art.isNotEmpty()) put("art", art) }.toString(),
    )
}
