package com.songies.songies.wear

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull

enum class Connection { CONNECTING, CONNECTED, NO_PHONE, CLOSED }

/** One page of a folder; null items when it could not be had. */
typealias Page = FromPhone.Page

/** What the watch knows of the phone app, and its commands to it. */
class Remote(
    private val link: PhoneLink,
    private val scope: CoroutineScope,
    private val clock: () -> Long,
) {
    private val _connection = MutableStateFlow(Connection.CONNECTING)
    val connection: StateFlow<Connection> = _connection.asStateFlow()

    private val _problem = MutableStateFlow<String?>(null)

    /** Why the phone can't be reached, when the link knows (SON-63). */
    val problem: StateFlow<String?> = _problem.asStateFlow()

    private val _playback = MutableStateFlow<Playback?>(null)
    val playback: StateFlow<Playback?> = _playback.asStateFlow()

    private val _cover = MutableStateFlow<ByteArray?>(null)

    /** The playing song's cover (a JPEG); the last one's until it is here. */
    val cover: StateFlow<ByteArray?> = _cover.asStateFlow()

    /** The [Playback.art] that [cover] is, or that is being fetched. */
    private var coverArt = ""
    private var fetching: Job? = null

    private var turnedAt: Long? = null
    private var sendingVolume: Job? = null

    private val waiting = mutableMapOf<Int, CompletableDeferred<FromPhone?>>()
    private var lastId = 0
    private var receiving: Job? = null
    private var greeting: Job? = null

    /** The app is on the screen: follow the phone. */
    fun start() {
        if (greeting != null) return
        receiving = scope.launch { link.messages.collect(::onMessage) }
        greeting = scope.launch {
            while (true) {
                val sent = link.send(encode("hello"))
                _problem.value = if (sent) null else link.problem
                if (!sent) {
                    _connection.value = Connection.NO_PHONE
                } else if (_connection.value == Connection.NO_PHONE) {
                    _connection.value = Connection.CONNECTING
                }
                // The phone keeps telling for 25 s after a hello.
                delay(if (_connection.value == Connection.CONNECTED) 10_000 else 3_000)
            }
        }
    }

    /** The app left the screen: the phone need not tell any more. */
    fun stop() {
        greeting?.cancel()
        greeting = null
        receiving?.cancel()
        receiving = null
        waiting.values.forEach { it.complete(null) }
        waiting.clear()
        scope.launch { link.send(encode("bye")) }
    }

    fun toggle() = command("toggle") { it.copy(playing = !it.playing) }
    fun next() = command("next")
    fun previous() = command("previous")

    /** Turns the phone's volume by [steps]; shown at once. */
    fun turnVolume(steps: Int) {
        val p = _playback.value ?: return
        if (p.volumeMax <= 0) return
        turnedAt = clock()
        _playback.value = p.copy(volume = (p.volume + steps).coerceIn(0, p.volumeMax))
        // A turn is many steps: only where it has got to is sent, now and then.
        if (sendingVolume?.isActive == true) return
        sendingVolume = scope.launch {
            var sent: Int? = null
            while (true) {
                delay(VOLUME_SEND_MS)
                // Turned on while the last one was being sent: once more.
                val to = _playback.value?.volume
                if (to == null || to == sent) return@launch
                if (!link.send(encode("volume", "to" to to))) {
                    _connection.value = Connection.NO_PHONE
                    return@launch
                }
                sent = to
            }
        }
    }

    private fun fetchCover(art: String) {
        if (art == coverArt) return
        coverArt = art
        fetching?.cancel()
        if (art.isEmpty()) {
            _cover.value = null
            return
        }
        fetching = scope.launch {
            val jpeg = (ask("art", "ref" to art) as? FromPhone.Art)?.jpeg
            _cover.value = jpeg
            // The next state asks again.
            if (jpeg == null) coverArt = ""
        }
    }

    /** [guess] shows at once; the phone's answer follows. */
    private fun command(op: String, guess: ((Playback) -> Playback)? = null) {
        val now = clock()
        val p = _playback.value
        if (guess != null && p != null && p.loaded) {
            val position = (p.progress(now) * p.durationMs).toLong()
            _playback.value = guess(p.copy(positionMs = position, at = now))
        }
        scope.launch {
            if (!link.send(encode(op))) _connection.value = Connection.NO_PHONE
        }
    }

    /** A page of [folder] from [offset]; null when the phone didn't answer. */
    suspend fun page(folder: String, offset: Int): Page? =
        ask("list", "parent" to folder, "offset" to offset) as? Page

    /** Plays [item]; whether the phone did. */
    suspend fun play(item: String): Boolean =
        (ask("play", "item" to item) as? FromPhone.Played)?.ok == true

    private suspend fun ask(op: String, vararg args: Pair<String, Any>): FromPhone? {
        val id = ++lastId
        val answer = CompletableDeferred<FromPhone?>()
        waiting[id] = answer
        try {
            if (!link.send(encode(op, "id" to id, *args))) return null
            return withTimeoutOrNull(ANSWER_WAIT_MS) { answer.await() }
        } finally {
            waiting.remove(id)
        }
    }

    private fun onMessage(text: String) {
        when (val m = decode(text, clock())) {
            is FromPhone.State -> {
                // Just turned here: the phone may not have heard of it yet.
                val mine = _playback.value?.takeIf {
                    turnedAt?.let { at -> clock() - at < VOLUME_HOLD_MS } == true
                }
                _playback.value =
                    if (mine == null) m.playback else m.playback.copy(volume = mine.volume)
                _connection.value = Connection.CONNECTED
                fetchCover(m.playback.art)
            }
            is FromPhone.Page -> waiting.remove(m.re)?.complete(m)
            is FromPhone.Art -> waiting.remove(m.re)?.complete(m)
            is FromPhone.Failed -> waiting.remove(m.re)?.complete(null)
            is FromPhone.Played -> waiting.remove(m.re)?.complete(m)
            FromPhone.Closed -> {
                _connection.value = Connection.CLOSED
                _playback.value = null
                waiting.values.forEach { it.complete(null) }
                waiting.clear()
            }
            null -> Unit
        }
    }

    companion object {
        const val ANSWER_WAIT_MS = 8_000L
        const val VOLUME_SEND_MS = 100L
        const val VOLUME_HOLD_MS = 1_500L
    }
}
