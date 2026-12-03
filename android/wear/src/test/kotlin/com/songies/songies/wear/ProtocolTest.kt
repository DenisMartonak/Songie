package com.songies.songies.wear

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class ProtocolTest {
    // As WatchHost in lib/watch/watch_host.dart writes them.
    private val state = """{"v":1,"type":"state","loaded":true,"title":"T","artist":"A",
        "playing":true,"buffering":false,"pos":30000,"dur":120000,"speed":1.0}"""

    @Test
    fun state() {
        val p = (decode(state, 1000) as FromPhone.State).playback
        assertEquals("T", p.title)
        assertEquals(0.25f, p.progress(1000), 0.001f)
        // It runs on by itself while playing.
        assertEquals(0.5f, p.progress(31_000), 0.001f)
        assertEquals(1f, p.progress(999_000), 0f)
        assertEquals(0.25f, p.copy(playing = false).progress(31_000), 0.001f)
        assertEquals(0.5f, p.copy(speed = 2.0).progress(16_000), 0.001f)
        assertEquals(0f, p.copy(durationMs = 0).progress(1000), 0f)
    }

    @Test
    fun `volume and cover, which an older phone app doesn't tell`() {
        val old = (decode(state, 0) as FromPhone.State).playback
        assertEquals(0, old.volumeMax)
        assertEquals("", old.art)
        val p = (decode(
            state.replace("\"speed\"", "\"art\":\"x.jpg\",\"vol\":4,\"volMax\":15,\"speed\""),
            0,
        ) as FromPhone.State).playback
        assertEquals("x.jpg", p.art)
        assertEquals(4, p.volume)
        assertEquals(15, p.volumeMax)
        val art = decode("""{"v":1,"type":"art","re":2,"data":"AQID"}""", 0) as FromPhone.Art
        assertEquals(2, art.re)
        assertEquals(listOf<Byte>(1, 2, 3), art.jpeg.toList())
        assertNull(decode("""{"v":1,"type":"art","re":2,"data":"?"}""", 0))
    }

    @Test
    fun list() {
        val page = decode(
            """{"v":1,"type":"list","re":7,"parent":"playlists","offset":0,"total":2,"items":[
            {"id":"playlist/p","title":"Mix","detail":"3 songs","folder":true},
            {"id":"shuffle/p","title":"Shuffle"}]}""",
            0,
        ) as FromPhone.Page
        assertEquals(7, page.re)
        assertEquals(2, page.total)
        assertEquals(Item("playlist/p", "Mix", "3 songs", true), page.items[0])
        assertEquals(Item("shuffle/p", "Shuffle", "", false), page.items[1])
    }

    @Test
    fun `the closed answer of WatchPlugin`() {
        assertEquals(FromPhone.Closed, decode("""{"v":1,"type":"closed"}""", 0))
    }

    @Test
    fun `nonsense and other versions are ignored`() {
        for (bad in listOf("", "x", "[]", "{}", """{"v":1}""", """{"v":1,"type":"list"}""")) {
            assertNull(bad, decode(bad, 0))
        }
        assertNull(decode(state.replace("\"v\":1", "\"v\":2"), 0))
    }

    @Test
    fun commands() {
        val j = JSONObject(encode("list", "id" to 3, "parent" to "a/\"b\"", "offset" to 50))
        assertEquals(1, j.getInt("v"))
        assertEquals("list", j.getString("op"))
        assertEquals(3, j.getInt("id"))
        assertEquals("a/\"b\"", j.getString("parent"))
        assertFalse(JSONObject(encode("bye")).has("id"))
    }
}
