package com.songies.songies.wear

import android.graphics.Bitmap
import androidx.compose.ui.graphics.asAndroidBitmap
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.captureToImage
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onRoot
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performScrollToNode
import androidx.compose.ui.test.hasScrollToNodeAction
import androidx.compose.ui.test.hasText
import java.io.File
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** The whole app on the smallest Galaxy Watch screen, with a fake phone. */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [34], qualifiers = "w192dp-h192dp-small-notlong-round-watch-xhdpi-keyshidden-nonav")
class ScreensTest {
    @get:Rule
    val compose = createComposeRule()

    private val phone = FakePhone().apply {
        folders[FOLDER_PLAYLISTS] = listOf(
            Item("playlist/f", "Favorites", "12 songs", true),
            Item("playlist/p", "Road trip with a long name", "60 songs", true),
        )
        folders["playlist/p"] = listOf(Item("shuffle/p", "Shuffle", "", false)) +
            List(60) { Item("entry/p/$it", "Song number $it", "Artist $it", false) }
    }
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private var opened = 0

    @After
    fun tearDown() = scope.cancel()

    private fun show() {
        val remote = Remote(phone, scope) { 0L }
        remote.start()
        compose.setContent { WatchApp(remote, openOnPhone = { opened++ }, clock = { 0L }) }
        compose.waitForIdle()
    }

    /** Written for looking at, when SONGIES_SHOTS names a folder. */
    private fun shot(name: String) {
        val dir = System.getenv("SONGIES_SHOTS") ?: return
        val image = compose.onRoot().captureToImage().asAndroidBitmap()
        File(dir, "wear_$name.png").outputStream()
            .use { image.compress(Bitmap.CompressFormat.PNG, 100, it) }
    }

    private fun tap(text: String) {
        compose.onNodeWithText(text).performClick()
        compose.mainClock.advanceTimeBy(1000)
        compose.waitForIdle()
    }

    @Test
    fun `player shows the song and its buttons work`() {
        compose.mainClock.autoAdvance = false
        show()
        compose.mainClock.advanceTimeBy(1000)
        compose.onNodeWithText("Paper Lanterns").assertIsDisplayed()
        compose.onNodeWithText("The Invented Band").assertIsDisplayed()
        compose.onNodeWithContentDescription("Library").assertIsDisplayed()
        shot("player")
        compose.onNodeWithContentDescription("Pause").performClick()
        compose.mainClock.advanceTimeBy(500)
        compose.onNodeWithContentDescription("Play").assertIsDisplayed()
        compose.onNodeWithContentDescription("Next").performClick()
        compose.mainClock.advanceTimeBy(500)
        assertEquals(listOf("toggle", "next"), phone.ops.filter { it != "hello" })
    }

    @Test
    fun `a long title leaves every button on the screen`() {
        phone.title = "An Unreasonably Long Song Title That Goes On (Extended Version)"
        phone.artist = "An Artist With Quite a Long Name as Well"
        phone.playing = false
        show()
        compose.onNodeWithContentDescription("Library").assertIsDisplayed()
        shot("long")
    }

    @Test
    fun `playlist to song plays it and returns to the player`() {
        phone.playing = false
        show()
        compose.onNodeWithContentDescription("Library").performClick()
        compose.waitForIdle()
        shot("library")
        tap("Playlists")
        compose.onNodeWithText("Favorites").assertIsDisplayed()
        shot("playlists")
        tap("Road trip with a long name")
        compose.onNodeWithText("Shuffle").assertIsDisplayed()
        shot("songs")
        var played = ""
        phone.plays = { played = it; true }
        // On the second page: it is fetched as the list nears its end.
        val list = compose.onNode(hasScrollToNodeAction())
        list.performScrollToNode(hasText("Song number 48"))
        compose.waitForIdle()
        list.performScrollToNode(hasText("Song number 55"))
        tap("Song number 55")
        assertEquals("entry/p/55", played)
        compose.onNodeWithText("Paper Lanterns").assertIsDisplayed()
    }

    @Test
    fun `a song that cannot play says so`() {
        phone.playing = false
        phone.plays = { false }
        show()
        compose.onNodeWithContentDescription("Library").performClick()
        compose.waitForIdle()
        tap("Playlists")
        tap("Road trip with a long name")
        tap("Shuffle")
        compose.onNodeWithText("Couldn't play that").assertIsDisplayed()
    }

    @Test
    fun `nothing playing still offers play and the library`() {
        phone.loaded = false
        show()
        compose.onNodeWithText("Nothing playing").assertIsDisplayed()
        compose.onNodeWithContentDescription("Next").assertIsNotEnabled()
        compose.onNodeWithContentDescription("Play").assertIsDisplayed()
        shot("nothing")
    }

    @Test
    fun `a closed phone app can be opened from here`() {
        phone.running = false
        show()
        compose.onNodeWithText("Songies is closed on your phone").assertIsDisplayed()
        shot("closed")
        tap("Open on phone")
        assertEquals(1, opened)
    }

    @Test
    fun `no phone`() {
        phone.reachable = false
        show()
        compose.onNodeWithText("Can't reach Songies on your phone").assertIsDisplayed()
        shot("nophone")
    }
}
