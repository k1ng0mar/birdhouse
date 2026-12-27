package com.thatonebird.birdhouse.widgets

import HomeWidgetGlanceWidgetReceiver
import android.content.Context
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.glance.GlanceModifier
import androidx.glance.action.Action
import androidx.glance.action.clickable
import androidx.glance.appwidget.cornerRadius
import androidx.glance.background
import androidx.glance.layout.Alignment
import androidx.glance.layout.Box
import androidx.glance.layout.Column
import androidx.glance.layout.Row
import androidx.glance.layout.Spacer
import androidx.glance.layout.fillMaxWidth
import androidx.glance.layout.height
import androidx.glance.layout.padding
import androidx.glance.layout.width
import androidx.glance.text.FontWeight
import androidx.glance.text.Text
import androidx.glance.text.TextStyle
import androidx.glance.unit.ColorProvider

// Mega (large): days + streak pill, latest note, and the two actions that
// matter. Built in Widget Studio per the design; this is the fixed layout.
class MegaWidget : BirdhouseWidget("mega") {
    @Composable
    override fun Content(context: Context, data: WidgetData) {
        if (!data.paired) return SetupPlaceholder(context, this)
        val noteFrom = data.noteFrom.ifBlank { data.partnerName }
        WidgetShell(data.background(Nest.paper), { openApp(context) }, data.photoStyle) {
            Row(
                modifier = GlanceModifier.fillMaxWidth(),
                verticalAlignment = Alignment.Vertical.Top,
            ) {
                // defaultWeight on the inner column via a Box wrapper keeps
                // the streak pill pinned to the top-right.
                Box(modifier = GlanceModifier.defaultWeight()) {
                    Column {
                        WidgetLabel(
                            "${data.selfName} + ${data.partnerName}",
                            data.fg(Nest.mutedOnLight),
                        )
                        Text(
                            "${data.daysTogether} days",
                            style = TextStyle(
                                color = ColorProvider(data.fg(Nest.ink)),
                                fontSize = 44.sp,
                                fontWeight = FontWeight.Bold,
                            ),
                            maxLines = 1,
                        )
                    }
                }
                StreakPill(data.streakDays)
            }
            Spacer(GlanceModifier.height(12.dp))
            // Hide-text honoured here too (audit M3).
            val noteBody = when {
                data.hideText -> "$noteFrom left you a note."
                data.noteText.isNotBlank() -> data.noteText
                else -> "No note yet."
            }
            Text(
                noteBody,
                style = TextStyle(
                    color = ColorProvider(data.fg(Nest.ink)),
                    fontSize = 22.sp,
                    fontWeight = FontWeight.Bold,
                ),
                maxLines = 3,
            )
            Spacer(GlanceModifier.height(4.dp))
            WidgetSub("Note from $noteFrom", data.fg(Nest.mutedOnLight))
            Spacer(GlanceModifier.defaultWeight())
            // Facts, not actions: plan countdown and distance are read-only
            // pills (one-action rule). Both are opt-in data, so either can
            // be absent and the row collapses.
            val facts = buildList {
                if (data.nextPlanAtMs > 0L) add("Plan · ${daysUntil(data.nextPlanAtMs)}")
                if (data.distanceKm >= 0) add(formatDistance(data.distanceKm))
            }
            if (facts.isNotEmpty()) {
                Row(modifier = GlanceModifier.fillMaxWidth()) {
                    facts.forEach { fact ->
                        // 8% of the readable text colour over the card: a
                        // subtle chip in every theme, custom or default.
                        FactPill(fact, data.fg(Nest.ink).copy(alpha = 0.08f), data.fg(Nest.ink))
                        Spacer(GlanceModifier.width(8.dp))
                    }
                }
                Spacer(GlanceModifier.height(8.dp))
            }
            Row(modifier = GlanceModifier.fillMaxWidth()) {
                // One primary action: the thing that needs you today. Draw
                // stays reachable as a quiet text link, never a second button.
                ActionPill(
                    label = "Answer Spark",
                    background = data.fg(Nest.ink),
                    textColor = data.background(Nest.paper),
                    action = openApp(context, "daily-spark"),
                    modifier = GlanceModifier.defaultWeight(),
                )
                Spacer(GlanceModifier.width(8.dp))
                Text(
                    "Draw",
                    modifier = GlanceModifier
                        .clickable(openApp(context, "canvas"))
                        .padding(horizontal = 10.dp, vertical = 11.dp),
                    style = TextStyle(
                        color = ColorProvider(data.fg(Nest.mutedOnLight)),
                        fontSize = 14.sp,
                        fontWeight = FontWeight.Bold,
                    ),
                    maxLines = 1,
                )
            }
        }
    }
}

class MegaReceiver : HomeWidgetGlanceWidgetReceiver<MegaWidget>() {
    override val glanceAppWidget = MegaWidget()
}

@Composable
private fun StreakPill(streakDays: Int) {
    val label = if (streakDays == 1) "1 day streak" else "$streakDays day streak"
    Box(
        modifier = GlanceModifier
            .background(Nest.citron)
            .cornerRadius(999.dp)
            .padding(horizontal = 13.dp, vertical = 8.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            label,
            style = TextStyle(
                color = ColorProvider(Nest.ink),
                fontSize = 14.sp,
                fontWeight = FontWeight.Bold,
            ),
            maxLines = 1,
        )
    }
}

@Composable
private fun ActionPill(
    label: String,
    background: Color,
    textColor: Color,
    action: Action,
    modifier: GlanceModifier,
) {
    Box(
        modifier = modifier
            .background(background)
            .cornerRadius(999.dp)
            .clickable(action)
            .padding(horizontal = 12.dp, vertical = 11.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            label,
            style = TextStyle(
                color = ColorProvider(textColor),
                fontSize = 14.sp,
                fontWeight = FontWeight.Bold,
            ),
            maxLines = 1,
        )
    }
}

/** Read-only fact chip (distance, plan countdown). Never a click target. */
@Composable
private fun FactPill(label: String, tint: Color, textColor: Color) {
    Box(
        modifier = GlanceModifier
            .background(tint)
            .cornerRadius(999.dp)
            .padding(horizontal = 12.dp, vertical = 7.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            label,
            style = TextStyle(
                color = ColorProvider(textColor),
                fontSize = 13.sp,
                fontWeight = FontWeight.Medium,
            ),
            maxLines = 1,
        )
    }
}
