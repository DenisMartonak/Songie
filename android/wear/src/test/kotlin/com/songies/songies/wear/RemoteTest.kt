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
    fun `a phone out of reach says why, and forgets it once found`() = runTest {
        phone.reachable = false
        phone.problem = "No phone is connected to this watch"
        val r = remote()
        assertEquals("No phone is connected to this watch", r.problem.value)
        phone.reachable = true
        advanceTimeBy(3_100)
        assertEquals(null, r.problem.value)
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
    fun `turning the volume shows at once and sends where it ends up`() = runTest {
        val r = remote()
        repeat(4) { r.turnVolume(1) }
        assertEquals(9, r.playback.value?.volume)
        // What the phone told before it heard of this doesn't move it back.
        phone.tell()
        runCurrent()
        assertEquals(9, r.playback.value?.volume)
        advanceTimeBy(500)
        assertEquals(9, phone.volume)
        assertTrue(phone.volumesSet.size <= 2)
        // Later the phone's own buttons count again.
        advanceTimeBy(2_000)
        phone.volume = 3
        phone.tell()
        runCurrent()
        assertEquals(3, r.playback.value?.volume)
    }

    @Test
    fun `a long turn over a slow link ends where it was turned to`() = runTest {
        val r = remote()
        phone.sendTakesMs = 200
        repeat(8) {
            r.turnVolume(1)
            advanceTimeBy(70)
        }
        advanceTimeBy(1_000)
        assertEquals(13, phone.volume)
    }

    @Test
    fun `the volume stays within the phone's range`() = runTest {
        val r = remote()
        r.turnVolume(-20)
        assertEquals(0, r.playback.value?.volume)
        r.turnVolume(99)
        advanceTimeBy(500)
        assertEquals(15, phone.volume)
    }

    @Test
    fun `fetches each cover once, and drops it for a song without`() = runTest {
        phone.art = "a.jpg"
        phone.covers["a.jpg"] = byteArrayOf(1)
        val r = remote()
        assertEquals(listOf<Byte>(1), r.cover.value?.toList())
        advanceTimeBy(31_000)
        assertEquals(1, phone.ops.count { it == "art" })
        phone.art = "b.jpg"
        phone.covers["b.jpg"] = byteArrayOf(2)
        phone.tell()
        runCurrent()
        assertEquals(listOf<Byte>(2), r.cover.value?.toList())
        phone.art = ""
        phone.tell()
        runCurrent()
        assertNull(r.cover.value)
    }

    @Test
    fun `a cover that could not be had is asked for again`() = runTest {
        phone.art = "a.jpg"
        val r = remote()
        assertNull(r.cover.value)
        phone.covers["a.jpg"] = byteArrayOf(1)
        advanceTimeBy(11_000)
        assertEquals(listOf<Byte>(1), r.cover.value?.toList())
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
