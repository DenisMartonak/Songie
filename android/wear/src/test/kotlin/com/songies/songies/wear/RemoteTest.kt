package com.songies.songies.wear

import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.async
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@OptIn(ExperimentalCoroutinesApi::class)
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class RemoteTest {
    private val phone = FakePhone()

    private fun TestScope.remote() =
        Remote(phone, backgroundScope) { testScheduler.currentTime }.also {
            it.start()
            runCurrent()
        }

    @Test
    fun `follows the phone while started, and says bye`() = runTest {
        val r = remote()
        assertEquals(Connection.CONNECTED, r.connection.value)
        assertEquals("Paper Lanterns", r.playback.value?.title)
        advanceTimeBy(31_000)
        assertEquals(4, phone.ops.count { it == "hello" })
        r.stop()
        advanceTimeBy(60_000)
        assertEquals("bye", phone.ops.last())
    }

    @Test
    fun `a phone out of reach is found again`() = runTest {
        phone.reachable = false
        val r = remote()
        assertEquals(Connection.NO_PHONE, r.connection.value)
        phone.reachable = true
        advanceTimeBy(3_100)
        assertEquals(Connection.CONNECTED, r.connection.value)
    }

    @Test
    fun `a closed phone app is told, and noticed once it opens`() = runTest {
        phone.running = false
        val r = remote()
        assertEquals(Connection.CLOSED, r.connection.value)
        assertNull(r.page(FOLDER_PLAYLISTS, 0))
        phone.running = true
        advanceTimeBy(3_100)
        assertEquals(Connection.CONNECTED, r.connection.value)
    }

    @Test
    fun `toggle shows at once, at the position reached`() = runTest {
        val r = remote()
        advanceTimeBy(5_000)
        r.toggle()
        val p = r.playback.value!!
        assertFalse(p.playing)
        // Told 70 s again by the second hello, after 3 s.
        assertEquals(72_000.0, p.positionMs.toDouble(), 50.0)
        runCurrent()
        assertFalse(r.playback.value!!.playing)
        assertTrue("toggle" in phone.ops)
    }

    @Test
    fun `lists and plays`() = runTest {
        phone.folders["playlist/p"] = List(60) { Item("entry/p/$it", "Song $it", "", false) }
        phone.plays = { it == "entry/p/3" }
        val r = remote()
        val first = r.page("playlist/p", 0)!!
        assertEquals(60, first.total)
        assertEquals(10, r.page("playlist/p", first.items.size)!!.items.size)
        assertTrue(r.play("entry/p/3"))
        assertFalse(r.play("entry/p/4"))
    }

    @Test
    fun `an unanswered list gives up`() = runTest {
        phone.answersLists = false
        val r = remote()
        val page = backgroundScope.async { r.page(FOLDER_PLAYLISTS, 0) }
        advanceTimeBy(Remote.ANSWER_WAIT_MS + 100)
        assertTrue(page.isCompleted)
        assertNull(page.await())
    }
}
