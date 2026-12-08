package com.local.movfinder.ui.theme

import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color

/** The app's dark cinema look. Port of Theme.swift. */
object MovTheme {
    val accent = Color(red = 1.0f, green = 0.36f, blue = 0.40f)
    val gradientStart = Color(red = 1.0f, green = 0.30f, blue = 0.38f)
    val gradientEnd = Color(red = 1.0f, green = 0.58f, blue = 0.25f)
    val gradient = Brush.linearGradient(listOf(gradientStart, gradientEnd))

    val backgroundColor = Color(red = 0.04f, green = 0.04f, blue = 0.07f)
    val radialTint = Color(red = 0.45f, green = 0.10f, blue = 0.28f)
}

private val colorScheme = darkColorScheme(
    primary = MovTheme.accent,
    secondary = MovTheme.accent,
    background = MovTheme.backgroundColor,
    surface = MovTheme.backgroundColor,
)

@Composable
fun MovFinderTheme(content: @Composable () -> Unit) {
    MaterialTheme(colorScheme = colorScheme, content = content)
}

@Composable
fun CinemaBackground(modifier: Modifier = Modifier) {
    androidx.compose.foundation.Canvas(modifier = modifier.fillMaxSize()) {
        drawRect(MovTheme.backgroundColor)
        drawCircle(
            brush = Brush.radialGradient(
                colors = listOf(MovTheme.radialTint.copy(alpha = 0.75f), Color.Transparent),
                center = Offset(size.width / 2f, 0f),
                radius = 520f * (size.width / 400f).coerceAtLeast(1f),
            ),
            radius = 520f * (size.width / 400f).coerceAtLeast(1f),
            center = Offset(size.width / 2f, 0f),
        )
    }
}
