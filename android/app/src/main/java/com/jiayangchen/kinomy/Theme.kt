package com.jiayangchen.kinomy

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import java.math.BigDecimal
import java.text.NumberFormat
import java.time.OffsetDateTime
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle
import java.util.Locale

object Cobalt {
    val Background = Color(0xFF0B0D14)
    val Surface = Color(0xFF161A26)
    val Surface2 = Color(0xFF232A3B)
    val Divider = Color(0xFF1F2533)
    val Text = Color(0xFFF4F6FB)
    val Muted = Color(0xFF98A0B3)
    val Accent = Color(0xFF3366FF)
    val AccentText = Color(0xFF7B9BFF)
    val Gain = Color(0xFF34D399)
    val Loss = Color(0xFFF87171)
    val Caramel = Color(0xFFD9833F)
}

private val inter = FontFamily(
    Font(R.font.inter_regular),
    Font(R.font.inter_medium, FontWeight.Medium),
    Font(R.font.inter_semibold, FontWeight.SemiBold),
    Font(R.font.inter_bold, FontWeight.Bold),
)
val displayFont = FontFamily(Font(R.font.bricolage_extrabold, FontWeight.ExtraBold))
private fun body(size: Int, weight: FontWeight = FontWeight.Normal) =
    TextStyle(fontFamily = inter, fontSize = size.sp, lineHeight = (size + 6).sp, fontWeight = weight)

private val KinomyColorScheme = darkColorScheme(
    primary = Cobalt.AccentText, onPrimary = Cobalt.Background,
    primaryContainer = Cobalt.Accent.copy(alpha = .18f), onPrimaryContainer = Cobalt.AccentText,
    background = Cobalt.Background, onBackground = Cobalt.Text,
    surface = Cobalt.Surface, onSurface = Cobalt.Text,
    surfaceVariant = Cobalt.Surface2, onSurfaceVariant = Cobalt.Muted,
    outline = Cobalt.Muted, outlineVariant = Cobalt.Divider, error = Cobalt.Loss,
    surfaceContainerLow = Cobalt.Background, surfaceContainer = Cobalt.Surface,
    surfaceContainerHigh = Cobalt.Surface2,
)

private val KinomyTypography = Typography(
    headlineLarge = TextStyle(
        fontFamily = displayFont, fontWeight = FontWeight.ExtraBold,
        fontSize = 32.sp, lineHeight = 35.sp, letterSpacing = (-.96).sp,
    ),
    bodyLarge = body(16), bodyMedium = body(14), bodySmall = body(12),
    titleLarge = body(22, FontWeight.SemiBold), titleMedium = body(16, FontWeight.SemiBold),
    titleSmall = body(14, FontWeight.SemiBold),
    labelLarge = body(15, FontWeight.SemiBold), labelMedium = body(13, FontWeight.Medium),
    labelSmall = body(11, FontWeight.Medium),
)

@Composable
fun KinomyTheme(content: @Composable () -> Unit) {
    MaterialTheme(
        colorScheme = KinomyColorScheme,
        typography = KinomyTypography,
        content = content,
    )
}

@Composable
fun Display(text: String, size: Int = 32, color: Color = Cobalt.Text) {
    Text(text, style = TextStyle(
        fontFamily = displayFont, fontWeight = FontWeight.ExtraBold,
        fontSize = size.sp, lineHeight = (size + 3).sp, letterSpacing = (-size * .03f).sp,
    ), color = color)
}

@Composable
fun Screen(title: String, content: @Composable ColumnScope.() -> Unit) {
    Column(
        Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(20.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        if (title.isNotEmpty()) Display(title)
        content()
    }
}

@Composable
fun Panel(modifier: Modifier = Modifier.fillMaxWidth(), content: @Composable ColumnScope.() -> Unit) {
    Surface(modifier, shape = RoundedCornerShape(28.dp), color = Cobalt.Surface) {
        Column(Modifier.padding(20.dp), verticalArrangement = Arrangement.spacedBy(12.dp), content = content)
    }
}

@Composable
fun Pill(
    label: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier.fillMaxWidth(),
    secondary: Boolean = false,
    enabled: Boolean = true,
) {
    Button(
        onClick = onClick,
        modifier = modifier.heightIn(min = 50.dp),
        enabled = enabled,
        colors = ButtonDefaults.buttonColors(
            containerColor = if (secondary) Cobalt.Surface2 else Cobalt.Accent,
            contentColor = Color.White,
        ),
    ) { Text(label) }
}

@Composable
fun Field(
    value: String,
    onChange: (String) -> Unit,
    label: String,
    keyboardOptions: KeyboardOptions = KeyboardOptions.Default,
    password: Boolean = false,
    singleLine: Boolean = true,
) {
    OutlinedTextField(
        value = value,
        onValueChange = onChange,
        label = { Text(label) },
        modifier = Modifier.fillMaxWidth(),
        singleLine = singleLine,
        shape = RoundedCornerShape(16.dp),
        keyboardOptions = keyboardOptions,
        visualTransformation = if (password) PasswordVisualTransformation() else VisualTransformation.None,
    )
}

@Composable
fun ErrorText(message: String?) {
    if (!message.isNullOrBlank()) Text(message, color = Cobalt.Loss)
}

@Composable
fun SectionLabel(text: String) {
    Text(text.uppercase(Locale.ROOT), color = Cobalt.Muted,
        style = MaterialTheme.typography.labelMedium, letterSpacing = .6.sp)
}

private val moneyFormatter = ThreadLocal.withInitial { NumberFormat.getCurrencyInstance(Locale.US) }
private val moneyInputRegex = Regex("[0-9]+(?:\\.[0-9]{0,2})?")
private val mediumDateFormatter = DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM)

fun money(cents: Long): String = moneyFormatter.get()!!.format(BigDecimal.valueOf(cents, 2))

fun moneyInput(value: String): Long? {
    val trimmed = value.trim()
    if (!moneyInputRegex.matches(trimmed)) return null
    return runCatching { trimmed.toBigDecimal().movePointRight(2).longValueExact() }.getOrNull()
}

fun rate(bps: Int): String = BigDecimal.valueOf(bps.toLong(), 2).stripTrailingZeros().toPlainString() + "%"

fun displayDate(value: String): String = runCatching {
    val time = OffsetDateTime.parse(value)
    time.atZoneSameInstant(java.time.ZoneId.systemDefault()).format(mediumDateFormatter)
}.getOrDefault(value)
