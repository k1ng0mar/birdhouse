package app.birdhouse.birdhouse.widgets

import HomeWidgetGlanceWidgetReceiver
import android.content.Context
import androidx.compose.runtime.Composable
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.glance.GlanceModifier
import androidx.glance.Image
import androidx.glance.ImageProvider
import androidx.glance.layout.Alignment
import androidx.glance.layout.Box
import androidx.glance.layout.Column
import androidx.glance.layout.ContentScale
import androidx.glance.layout.Spacer
import androidx.glance.layout.defaultWeight
import androidx.glance.layout.fillMaxSize
import androidx.glance.layout.fillMaxWidth
import androidx.glance.layout.height
import androidx.glance.text.FontWeight
import androidx.glance.text.Text
import androidx.glance.text.TextStyle
import androidx.glance.unit.ColorProvider

// Four more widgets from spec §11: Plans Countdown, Live Distance,
// Memories and a 1x1 Days Compact (Android has no lock-screen widgets).
// All data comes from the snapshot lib/session.dart publishes.

class PlansCountdownWidget : BirdhouseWidget("plans-countdown") {
    @Composable
    override fun Content(context: Context, data: WidgetData) {
        if (!data.paired) return SetupPlaceholder(context, this)
        WidgetShell(data.background(Nest.paper), { openApp(context, "plans-countdown") }, data.photoStyle) {
            WidgetLabel("Next plan", data.fg(Nest.mutedOnLight))
            Spacer(GlanceModifier.defaultWeight())
            Text(
                if (data.nextPlanTitle.isBlank()) "No plan yet" else data.nextPlanTitle,
                style = TextStyle(
                    color = ColorProvider(data.fg(Nest.ink)),
                    fontSize = 24.sp,
                    fontWeight = FontWeight.Bold,
                ),
                maxLines = 3,
            )
            Spacer(GlanceModifier.height(6.dp))
            WidgetSub(daysUntil(data.nextPlanAtMs), data.fg(Nest.mutedOnLight))
        }
    }
}

class PlansCountdownReceiver : HomeWidgetGlanceWidgetReceiver<PlansCountdownWidget>() {
    override val glanceAppWidget = PlansCountdownWidget()
}

class LiveDistanceWidget : BirdhouseWidget("live-distance") {
    @Composable
    override fun Content(context: Context, data: WidgetData) {
        if (!data.paired) return SetupPlaceholder(context, this)
        val sub = when {
            data.distanceKm < 0 -> "Location sharing is off"
            data.partnerSeenAtMs <= 0L -> "No last seen yet"
            data.hideText -> "${data.partnerName} saw it"
            else -> "${data.partnerName} seen ${relativeTime(data.partnerSeenAtMs)}"
        }
        WidgetShell(data.background(Nest.paper), { openApp(context) }, data.photoStyle) {
            WidgetLabel("${data.selfName} + ${data.partnerName}", data.fg(Nest.mutedOnLight))
            Spacer(GlanceModifier.defaultWeight())
            Text(
                formatDistance(data.distanceKm),
                style = TextStyle(
                    color = ColorProvider(data.fg(Nest.ink)),
                    fontSize = 40.sp,
                    fontWeight = FontWeight.Bold,
                ),
                maxLines = 1,
            )
            WidgetSub(sub, data.fg(Nest.mutedOnLight))
        }
    }
}

class LiveDistanceReceiver : HomeWidgetGlanceWidgetReceiver<LiveDistanceWidget>() {
    override val glanceAppWidget = LiveDistanceWidget()
}

class MemoriesWidget : BirdhouseWidget("memories") {
    @Composable
    override fun Content(context: Context, data: WidgetData) {
        if (!data.paired) return SetupPlaceholder(context, this)
        val photo = loadCanvasBitmap(data.memoryPath)
        WidgetShell(data.background(Nest.paper), { openApp(context, "memories") }, data.photoStyle) {
            WidgetLabel("Latest memory", data.fg(Nest.mutedOnLight))
            Spacer(GlanceModifier.height(8.dp))
            if (photo != null) {
                Image(
                    provider = ImageProvider(photo),
                    contentDescription = "Memory photo",
                    modifier = GlanceModifier
                        .fillMaxWidth()
                        .height(96.dp),
                    contentScale = ContentScale.Crop,
                )
            }
            Spacer(GlanceModifier.defaultWeight())
            Text(
                if (data.hideText) "A memory is saved." else
                    data.memoryTitle.ifBlank { "No memory yet" },
                style = TextStyle(
                    color = ColorProvider(data.fg(Nest.ink)),
                    fontSize = 20.sp,
                    fontWeight = FontWeight.Bold,
                ),
                maxLines = 2,
            )
            Spacer(GlanceModifier.height(4.dp))
            WidgetSub(relativeTime(data.memoryAtMs), data.fg(Nest.mutedOnLight))
        }
    }
}

class MemoriesReceiver : HomeWidgetGlanceWidgetReceiver<MemoriesWidget>() {
    override val glanceAppWidget = MemoriesWidget()
}

class DaysCompactWidget : BirdhouseWidget("days-compact") {
    @Composable
    override fun Content(context: Context, data: WidgetData) {
        if (!data.paired) return SetupPlaceholder(context, this)
        WidgetShell(
            data.background(Nest.paper),
            { openApp(context) },
            data.photoStyle,
            padding = 10.dp,
        ) {
            Box(
                modifier = GlanceModifier.fillMaxSize(),
                contentAlignment = Alignment.Center,
            ) {
                Column {
                    Text(
                        "${data.daysTogether}",
                        style = TextStyle(
                            color = ColorProvider(data.fg(Nest.ink)),
                            fontSize = 34.sp,
                            fontWeight = FontWeight.Bold,
                        ),
                        maxLines = 1,
                    )
                    Text(
                        "days",
                        style = TextStyle(
                            color = ColorProvider(data.fg(Nest.mutedOnLight)),
                            fontSize = 12.sp,
                            fontWeight = FontWeight.Medium,
                        ),
                        maxLines = 1,
                    )
                }
            }
        }
    }
}

class DaysCompactReceiver : HomeWidgetGlanceWidgetReceiver<DaysCompactWidget>() {
    override val glanceAppWidget = DaysCompactWidget()
}
