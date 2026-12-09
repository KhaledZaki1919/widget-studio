package com.khaled.widgetstudio.ui

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.border
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.size
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.Slider
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import com.khaled.widgetstudio.design.ImageProcessing
import com.khaled.widgetstudio.design.WallpaperCrop
import com.khaled.widgetstudio.spec.Frame
import com.khaled.widgetstudio.spec.LayerContent
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlin.math.roundToInt

/**
 * ADR-033: a "transparent" background on Android. The user picks a screenshot of the home screen
 * and moves a frame of the widget's shape over the spot where the widget sits; that part becomes
 * the design's bottom photo layer.
 */
@Composable
fun WallpaperDialog(state: EditorState, onDismiss: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val density = LocalDensity.current
    var screenshot by remember { mutableStateOf<Bitmap?>(null) }
    var viewWidth by remember { mutableStateOf(1) }
    var left by remember { mutableStateOf(0.1f) }
    var top by remember { mutableStateOf(0.2f) }
    var widthShare by remember { mutableStateOf(0.45f) }
    var failed by remember { mutableStateOf(false) }
    val spec = state.design.spec
    val aspect = (spec.canvasWidth / spec.canvasHeight).toFloat()
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        if (uri != null) scope.launch {
            screenshot = withContext(Dispatchers.IO) { context.contentResolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it) } }
        }
    }
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(tr("Transparent background", "خلفية شفافة")) },
        text = {
            androidx.compose.foundation.layout.Column {
                Text(tr("Take a screenshot of the home screen where the widget will go, pick it, and move the frame over that spot.",
                    "خذ لقطة للشاشة الرئيسية حيث سيوضع الويدجت، واخترها، وحرّك الإطار فوق ذلك المكان."))
                Button(onClick = { picker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly)) }) {
                    Text(if (screenshot == null) tr("Pick the screenshot", "اختر لقطة الشاشة") else tr("Change the screenshot", "غيّر لقطة الشاشة"))
                }
                screenshot?.let { shot ->
                    val shotAspect = shot.width.toFloat() / shot.height
                    Box(Modifier.fillMaxWidth(0.6f).aspectRatio(shotAspect).onSizeChanged { viewWidth = it.width }) {
                        Image(shot.asImageBitmap(), null, Modifier.fillMaxWidth().aspectRatio(shotAspect))
                        val frameWidth = widthShare * viewWidth
                        val frameHeight = frameWidth / aspect
                        Box(
                            Modifier.offset { IntOffset((left * viewWidth).roundToInt(), (top * viewWidth / shotAspect).roundToInt()) }
                                .size(with(density) { frameWidth.toDp() }, with(density) { frameHeight.toDp() })
                                .border(2.dp, Color.Red)
                                .pointerInput(viewWidth) {
                                    detectDragGestures { change, amount ->
                                        change.consume()
                                        left = (left + amount.x / viewWidth).coerceIn(0f, 1f - widthShare)
                                        top = (top + amount.y / (viewWidth / shotAspect)).coerceIn(0f, (1f - widthShare * shotAspect / aspect).coerceAtLeast(0f))
                                    }
                                },
                        )
                    }
                    Text(tr("Frame size", "حجم الإطار"))
                    Slider(value = widthShare, valueRange = 0.15f..1f, onValueChange = { widthShare = it; left = left.coerceAtMost(1f - it) })
                }
                if (failed) Text(tr("This design already shows a photo, so it can't have a transparent background.", "هذا التصميم يعرض صورة بالفعل، فلا يمكن وضع خلفية شفافة له."), color = Color.Red)
            }
        },
        confirmButton = {
            TextButton(enabled = screenshot != null, onClick = {
                val shot = screenshot ?: return@TextButton
                val x = (left * shot.width).roundToInt().coerceIn(0, shot.width - 2)
                val y = (top * shot.height).roundToInt().coerceIn(0, shot.height - 2)
                val w = (widthShare * shot.width).roundToInt().coerceIn(1, shot.width - x)
                val h = (w / aspect).roundToInt().coerceIn(1, shot.height - y)
                val updated = WallpaperCrop.addingBackgroundLayer(state.design)
                if (updated == null) {
                    failed = true
                    return@TextButton
                }
                val crop = Bitmap.createBitmap(shot, x, y, w, h)
                val photo = ImageProcessing.prepare(crop, Frame(0.0, 0.0, spec.canvasWidth, spec.canvasHeight), LayerContent.Image("user_image", "fill", null, null))
                state.update { updated }
                state.newPhoto = photo
                onDismiss()
            }) { Text(tr("Use", "استخدم")) }
        },
        dismissButton = {
            androidx.compose.foundation.layout.Row {
                if (WallpaperCrop.hasBackground(state.design)) TextButton(onClick = {
                    state.update { WallpaperCrop.removingBackground(it) }
                    state.newPhoto = null
                    onDismiss()
                }) { Text(tr("Remove", "إزالة")) }
                TextButton(onClick = onDismiss) { Text(tr("Cancel", "إلغاء")) }
            }
        },
    )
}
