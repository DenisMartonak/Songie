package com.songies.songies.wear

import android.graphics.BitmapFactory
import android.os.SystemClock
import androidx.annotation.DrawableRes
import androidx.compose.animation.Crossfade
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.basicMarquee
import androidx.compose.foundation.focusable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.rotary.onRotaryScrollEvent
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.wear.compose.foundation.lazy.ScalingLazyColumn
import androidx.wear.compose.foundation.requestFocusOnHierarchyActive
import androidx.wear.compose.foundation.lazy.rememberScalingLazyListState
import androidx.wear.compose.material3.AppScaffold
import androidx.wear.compose.material3.Button
import androidx.wear.compose.material3.ButtonDefaults
import androidx.wear.compose.material3.CircularProgressIndicator
import androidx.wear.compose.material3.ColorScheme
import androidx.wear.compose.material3.FilledIconButton
import androidx.wear.compose.material3.Icon
import androidx.wear.compose.material3.IconButton
import androidx.wear.compose.material3.IconButtonDefaults
import androidx.wear.compose.material3.ListHeader
import androidx.wear.compose.material3.MaterialTheme
import androidx.wear.compose.material3.ProgressIndicatorDefaults
import androidx.wear.compose.material3.ScreenScaffold
import androidx.wear.compose.material3.Text
import androidx.wear.compose.navigation.SwipeDismissableNavHost
import androidx.wear.compose.navigation.composable
import androidx.wear.compose.navigation.rememberSwipeDismissableNavController
import kotlin.math.abs
import kotlin.math.roundToInt
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** Songies' default accent. */
private val Accent = Color(0xFF1DB954)

private const val PLAYER = "player"
private const val LIBRARY = "library"
private const val FOLDER = "folder"

/** How far the bezel or crown turns for one step of volume. */
private const val VOLUME_STEP_PX = 48f

private val libraryItems = listOf(
    Item(FOLDER_PLAYLISTS, "Playlists", "", folder = true),
    Item(FOLDER_RECENT, "Recently played", "", folder = true),
)

@Composable
fun WatchApp(
    remote: Remote,
    openOnPhone: () -> Unit,
    clock: () -> Long = SystemClock::elapsedRealtime,
) {
    MaterialTheme(
        // The phone app's default theme, on a watch's black.
        colorScheme = ColorScheme(
            primary = Accent,
            onPrimary = Color.Black,
            surfaceContainerLow = Color(0xFF1E1E1E),
            surfaceContainer = Color(0xFF2A2A2A),
            surfaceContainerHigh = Color(0xFF363636),
            onSurface = Color.White,
            onSurfaceVariant = Color(0xFFB3B3B3),
        ),
    ) {
        AppScaffold {
            val nav = rememberSwipeDismissableNavController()
            // The folders opened on the way, so a title needs no escaping in
            // a route; a folder's screen is the one at its depth.
            val path = remember { mutableStateListOf<Item>() }
            fun open(folder: Item, depth: Int) {
                while (path.size > depth) path.removeAt(path.lastIndex)
                path.add(folder)
                nav.navigate("$FOLDER/$depth")
            }
            SwipeDismissableNavHost(nav, startDestination = PLAYER) {
                composable(PLAYER) {
                    PlayerScreen(remote, openOnPhone, clock) { nav.navigate(LIBRARY) }
                }
                composable(LIBRARY) {
                    ListScreen("Library", libraryItems) { open(it, 0) }
                }
                composable("$FOLDER/{depth}") { entry ->
                    val depth = entry.arguments?.getString("depth")?.toIntOrNull() ?: 0
                    val folder = remember { path.getOrNull(depth) }
                    if (folder != null) {
                        FolderScreen(
                            remote,
                            folder,
                            onFolder = { open(it, depth + 1) },
                            onPlaying = { nav.popBackStack(PLAYER, inclusive = false) },
                        )
                    }
                }
            }
        }
    }
}

// --- player ------------------------------------------------------------------

@Composable
private fun PlayerScreen(
    remote: Remote,
    openOnPhone: () -> Unit,
    clock: () -> Long,
    onLibrary: () -> Unit,
) {
    val connection by remote.connection.collectAsState()
    val problem by remote.problem.collectAsState()
    val playback by remote.playback.collectAsState()
    val p = playback
    ScreenScaffold {
        when {
            connection == Connection.NO_PHONE -> Message(
                "Can't reach Songies on your phone",
                problem ?: "Is the phone near, with the newest Songies on it?",
            )
            connection == Connection.CLOSED -> Message(
                "Songies is closed on your phone",
                action = "Open on phone",
                onAction = openOnPhone,
            )
            p == null -> Box(Modifier.fillMaxSize(), Alignment.Center) {
                CircularProgressIndicator()
            }
            else -> Player(remote, p, clock, onLibrary)
        }
    }
}

@Composable
private fun Player(
    remote: Remote,
    p: Playback,
    clock: () -> Long,
    onLibrary: () -> Unit,
) {
    var now by remember { mutableLongStateOf(clock()) }
    LaunchedEffect(p) {
        now = clock()
        while (p.playing && !p.buffering) {
            delay(1000)
            now = clock()
        }
    }
    // The bezel (or crown) turns the phone's volume, shown for a moment in the
    // artist's place.
    val haptics = LocalHapticFeedback.current
    var turned by remember { mutableFloatStateOf(0f) }
    var turns by remember { mutableIntStateOf(0) }
    var showVolume by remember { mutableStateOf(false) }
    LaunchedEffect(turns) {
        if (turns == 0) return@LaunchedEffect
        showVolume = true
        delay(1500)
        showVolume = false
    }
    val volume = Modifier
        .onRotaryScrollEvent { e ->
            if (p.volumeMax > 0) {
                turned += e.verticalScrollPixels
                // A bezel's click is one event well past this; a crown sends
                // many small ones.
                if (abs(turned) >= VOLUME_STEP_PX) {
                    remote.turnVolume(if (turned > 0) 1 else -1)
                    haptics.performHapticFeedback(HapticFeedbackType.SegmentTick)
                    turned = 0f
                    turns++
                }
            }
            true
        }
        .requestFocusOnHierarchyActive()
        .focusable()
    Box(volume.fillMaxSize(), Alignment.Center) {
        if (p.loaded) Cover(remote)
        if (p.loaded && p.durationMs > 0) {
            CircularProgressIndicator(
                progress = { p.progress(now) },
                modifier = Modifier.fillMaxSize().padding(2.dp),
                strokeWidth = 4.dp,
                colors = ProgressIndicatorDefaults.colors(),
            )
        }
        Column(
            Modifier.fillMaxWidth().padding(start = 14.dp, end = 14.dp, top = 12.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Text(
                if (p.loaded) p.title else "Nothing playing",
                // A long one scrolls by: two lines would reach the clock.
                Modifier.padding(horizontal = 18.dp).basicMarquee(),
                style = MaterialTheme.typography.titleMedium,
                maxLines = 1,
            )
            if (showVolume) {
                Text(
                    "Volume ${(p.volume * 100f / p.volumeMax.coerceAtLeast(1)).roundToInt()}%",
                    style = MaterialTheme.typography.bodySmall,
                    maxLines = 1,
                )
            } else if (p.loaded && p.artist.isNotBlank()) {
                Text(
                    p.artist,
                    Modifier.padding(horizontal = 10.dp),
                    style = MaterialTheme.typography.bodySmall,
                    // Lighter than elsewhere: it is read on a cover.
                    color = Color(0xFFE0E0E0),
                    textAlign = TextAlign.Center,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            Spacer(Modifier.height(6.dp))
            val plain = IconButtonDefaults.iconButtonColors(
                contentColor = MaterialTheme.colorScheme.onSurface,
            )
            Row(
                horizontalArrangement = Arrangement.spacedBy(4.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                IconButton(onClick = remote::previous, enabled = p.loaded, colors = plain) {
                    Glyph(R.drawable.ic_previous, "Previous", 28)
                }
                FilledIconButton(
                    onClick = remote::toggle,
                    modifier = Modifier.size(56.dp),
                ) {
                    if (p.playing) {
                        Glyph(R.drawable.ic_pause, "Pause", 32)
                    } else {
                        Glyph(R.drawable.ic_play, "Play", 32)
                    }
                }
                IconButton(onClick = remote::next, enabled = p.loaded, colors = plain) {
                    Glyph(R.drawable.ic_next, "Next", 28)
                }
            }
            IconButton(onClick = onLibrary, colors = plain) {
                Glyph(R.drawable.ic_library, "Library", 24)
            }
        }
    }
}

/** The song's cover over the whole screen, dimmed so white text reads on it. */
@Composable
private fun Cover(remote: Remote) {
    val jpeg by remote.cover.collectAsState()
    val image = remember(jpeg) {
        jpeg?.let { BitmapFactory.decodeByteArray(it, 0, it.size) }?.asImageBitmap()
    }
    Crossfade(image, Modifier.fillMaxSize(), label = "cover") {
        if (it != null) {
            Image(it, null, Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
            Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.6f)))
        }
    }
}

@Composable
private fun Glyph(@DrawableRes id: Int, label: String?, size: Int) =
    Icon(painterResource(id), label, Modifier.size(size.dp))

// --- library -----------------------------------------------------------------

@Composable
private fun FolderScreen(
    remote: Remote,
    folder: Item,
    onFolder: (Item) -> Unit,
    onPlaying: () -> Unit,
) {
    val items = remember { mutableStateListOf<Item>() }
    var total by remember { mutableIntStateOf(-1) }
    var failed by remember { mutableStateOf(false) }
    // How much of the list is wanted; more as its end comes into view.
    var wanted by remember { mutableIntStateOf(1) }
    var attempt by remember { mutableIntStateOf(0) }
    LaunchedEffect(wanted, attempt) {
        failed = false
        while (items.size < wanted && (total < 0 || items.size < total)) {
            val page = remote.page(folder.id, items.size)
            if (page == null) {
                failed = true
                return@LaunchedEffect
            }
            total = page.total
            items.addAll(page.items)
            if (page.items.isEmpty()) return@LaunchedEffect
        }
    }
    val scope = rememberCoroutineScope()
    var starting by remember { mutableStateOf(false) }
    var refused by remember { mutableStateOf(false) }
    when {
        refused -> Message("Couldn't play that", action = "Back") { refused = false }
        failed && items.isEmpty() ->
            Message("No answer from your phone", action = "Try again") { attempt++ }
        total < 0 || starting -> ScreenScaffold {
            Box(Modifier.fillMaxSize(), Alignment.Center) { CircularProgressIndicator() }
        }
        items.isEmpty() -> Message("Nothing here yet")
        else -> ListScreen(
            folder.title,
            items,
            onEnd = { if (items.size < total) wanted = items.size + 1 },
        ) { item ->
            if (item.folder) {
                onFolder(item)
            } else {
                starting = true
                scope.launch {
                    val ok = remote.play(item.id)
                    starting = false
                    if (ok) onPlaying() else refused = true
                }
            }
        }
    }
}

@Composable
private fun ListScreen(
    title: String,
    items: List<Item>,
    onEnd: () -> Unit = {},
    onItem: (Item) -> Unit,
) {
    val state = rememberScalingLazyListState()
    ScreenScaffold(scrollState = state) { padding ->
        ScalingLazyColumn(
            Modifier.fillMaxSize(),
            state = state,
            contentPadding = padding,
        ) {
            item {
                ListHeader {
                    Text(title, maxLines = 2, overflow = TextOverflow.Ellipsis, textAlign = TextAlign.Center)
                }
            }
            items(items.size, key = { items[it].id }) { i ->
                val item = items[i]
                if (i == items.lastIndex) LaunchedEffect(items.size) { onEnd() }
                val shuffle = item.id.startsWith("shuffle/")
                Button(
                    onClick = { onItem(item) },
                    modifier = Modifier.fillMaxWidth(),
                    colors = if (shuffle) {
                        ButtonDefaults.buttonColors()
                    } else {
                        ButtonDefaults.filledTonalButtonColors()
                    },
                    icon = if (shuffle) {
                        { Glyph(R.drawable.ic_shuffle, null, 24) }
                    } else {
                        null
                    },
                    secondaryLabel = item.detail.takeIf { it.isNotBlank() }?.let { detail ->
                        { Text(detail, maxLines = 1, overflow = TextOverflow.Ellipsis) }
                    },
                ) {
                    Text(item.title, maxLines = 2, overflow = TextOverflow.Ellipsis)
                }
            }
        }
    }
}

@Composable
private fun Message(
    title: String,
    detail: String? = null,
    action: String? = null,
    onAction: () -> Unit = {},
) = ScreenScaffold {
    Column(
        Modifier.fillMaxSize().padding(horizontal = 22.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterVertically),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Text(title, style = MaterialTheme.typography.titleMedium, textAlign = TextAlign.Center)
        if (detail != null) {
            Text(
                detail,
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                textAlign = TextAlign.Center,
            )
        }
        if (action != null) {
            Button(onClick = onAction) { Text(action) }
        }
    }
}
