package com.jiayangchen.kinomy

import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.layout.Row
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay

/**
 * A number whose characters roll like Coinbase's prices: each changed digit
 * slides up when the value rises and down when it falls. Characters line up
 * from the right, so "$9.99" -> "$10.01" keeps the cents in place. With pulse,
 * the text flashes green or red for a moment.
 */
@Composable
fun RollingNumber(
    text: String,
    value: Double,
    style: TextStyle,
    modifier: Modifier = Modifier,
    color: Color = Cobalt.Text,
    pulse: Boolean = false,
) {
    // The direction of the latest change, settled after each composition.
    val last = remember { DoubleArray(1) { value } }
    val dir = remember { IntArray(1) { 1 } }
    if (value != last[0]) dir[0] = if (value > last[0]) 1 else -1
    val up = dir[0] > 0
    SideEffect { last[0] = value }

    var flash by remember { mutableStateOf<Color?>(null) }
    val previous = remember { DoubleArray(1) { value } }
    LaunchedEffect(value) {
        val before = previous[0]
        previous[0] = value
        if (!pulse || before == value) return@LaunchedEffect
        flash = if (value > before) Cobalt.Gain else Cobalt.Loss
        delay(700)
        flash = null
    }
    val shown by animateColorAsState(flash ?: color, tween(if (flash != null) 150 else 600), label = "rolling-color")

    Row(modifier.clearAndSetSemantics { contentDescription = text }) {
        val chars = text.toList()
        chars.forEachIndexed { i, c ->
            key(chars.size - i) {
                AnimatedContent(
                    targetState = c,
                    modifier = Modifier.clipToBounds(),
                    transitionSpec = {
                        val motion = spring<IntOffset>(dampingRatio = Spring.DampingRatioLowBouncy, stiffness = Spring.StiffnessMediumLow)
                        if (up) {
                            (slideInVertically(motion) { it } + fadeIn()) togetherWith (slideOutVertically(motion) { -it } + fadeOut())
                        } else {
                            (slideInVertically(motion) { -it } + fadeIn()) togetherWith (slideOutVertically(motion) { it } + fadeOut())
                        }
                    },
                    label = "rolling-char",
                ) { ch -> Text(ch.toString(), style = style, color = shown) }
            }
        }
    }
}

/** [Display]'s look, with tabular digits so rolling numbers don't jitter. */
fun displayStyle(size: Int) = TextStyle(
    fontFamily = displayFont, fontWeight = FontWeight.ExtraBold,
    fontSize = size.sp, lineHeight = (size + 3).sp, letterSpacing = (-size * .03f).sp,
    fontFeatureSettings = "tnum",
)

/** A big rolling money balance, styled like [Display]. */
@Composable
fun RollingMoney(cents: Long, size: Int = 32, color: Color = Cobalt.Text, pulse: Boolean = true) {
    RollingNumber(money(cents), cents.toDouble(), displayStyle(size), color = color, pulse = pulse)
}
