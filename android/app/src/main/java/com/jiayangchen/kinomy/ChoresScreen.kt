package com.jiayangchen.kinomy

import android.app.DatePickerDialog
import android.app.TimePickerDialog
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ImageDecoder
import android.content.Context
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import java.io.ByteArrayOutputStream
import java.io.File
import java.time.LocalDate
import java.time.LocalTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

@Serializable
private data class ChoreMember(
    @SerialName("membership_id") val id: String,
    @SerialName("display_name") val name: String,
)

@Serializable
private data class ChoreOccurrenceUi(
    @SerialName("occurrence_id") val id: String,
    val title: String,
    @SerialName("price_cents") val price: Long,
    @SerialName("due_at") val dueAt: String? = null,
    val status: String,
    val assignee: ChoreMember? = null,
    @SerialName("has_photo") val hasPhoto: Boolean,
    @SerialName("submit_note") val submitNote: String? = null,
    @SerialName("review_note") val reviewNote: String? = null,
)

@Serializable
private data class ChoreTemplateUi(
    @SerialName("chore_id") val id: String,
    val title: String,
    @SerialName("price_cents") val price: Long,
    val repeat: String,
    @SerialName("days_of_week") val days: List<Int>? = null,
    val assignee: ChoreMember? = null,
    @SerialName("due_on") val dueOn: String? = null,
)

@Serializable
private data class ChoresUi(val occurrences: List<ChoreOccurrenceUi>, val templates: List<ChoreTemplateUi>)

private val ongoingChoreStatuses = setOf("open", "claimed", "sent_back")

@Composable
fun ChoresScreen(app: AppModel) = key(app.familyId) {
    val family = app.familyId
    val action = remember { FeatureAction() }
    val scope = rememberCoroutineScope()
    var data by remember { mutableStateOf<ChoresUi?>(null) }
    var page by rememberSaveable { mutableStateOf("list") }
    var selectedId by rememberSaveable { mutableStateOf<String?>(null) }
    var revision by remember { mutableIntStateOf(0) }
    fun back() {
        selectedId = null
        page = "list"
        revision++
    }
    LaunchedEffect(revision, app.home?.unreadNotifications) {
        action.run { data = app.api.call("chores", "family_id" to family) }
    }
    val selected = data?.occurrences?.firstOrNull { it.id == selectedId }
    when (page) {
        "create" -> CreateChore(app, ::back)
        "templates" -> FeaturePage("All chores", ::back, action) {
            data?.templates.orEmpty().forEach { template ->
                val schedule = when (template.repeat) {
                    "weekly" -> "Weekly " + template.days.orEmpty().mapNotNull { weekdays.getOrNull(it)?.take(3) }.joinToString()
                    "daily" -> "Daily"
                    else -> template.dueOn?.let { "Once, $it" } ?: "Once"
                }
                Panel {
                    FeatureRow(template.title, "${money(template.price)} · $schedule · ${template.assignee?.name ?: "Anyone"}") {
                        TextButton(enabled = !action.busy, onClick = {
                            scope.launch {
                                action.run {
                                    app.api.run("archive_chore", "family_id" to family, "chore_id" to template.id)
                                    data = app.api.call("chores", "family_id" to family)
                                }
                            }
                        }) { Text("Archive", color = MaterialTheme.colorScheme.error) }
                    }
                }
            }
            if (data?.templates.isNullOrEmpty()) Text("No active chores")
        }
        "review", "submit" -> {
            if (selected == null) FeaturePage("Chores", ::back, action) {
                if (action.busy) CircularProgressIndicator() else Text("This chore is no longer available.")
            } else if (page == "review") ReviewChore(app, selected, ::back)
            else SubmitChore(app, selected, ::back)
        }
        else -> FeaturePage("Chores", action = action, onRefresh = { revision++ }) {
            if (app.isParent) Pill("New chore", { page = "create" })
            val items = data?.occurrences.orEmpty()
            val mine = items.filter { it.assignee?.id == app.current?.membershipId && it.assignee != null }
            val sections = if (app.isParent) listOf(
                "Needs review" to items.filter { it.status == "submitted" },
                "In progress" to items.filter { it.status in ongoingChoreStatuses },
                "Paid" to items.filter { it.status == "approved" },
            ) else listOf(
                "To do" to mine.filter { it.status in ongoingChoreStatuses },
                "Up for grabs" to items.filter { it.status == "open" && it.assignee == null },
                "Waiting for a parent" to mine.filter { it.status == "submitted" },
                "Paid" to mine.filter { it.status == "approved" },
            )
            if (data == null && action.busy) CircularProgressIndicator()
            if (data != null && sections.all { it.second.isEmpty() }) Panel {
                Text(if (app.isParent) "Post a chore with a price. Kids claim it, send a photo, and you approve to pay."
                    else "No chores right now. Check back later.")
            }
            sections.filter { it.second.isNotEmpty() }.forEach { (label, chores) ->
                Text(label, style = MaterialTheme.typography.titleMedium)
                Panel {
                    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        chores.forEachIndexed { index, chore ->
                            if (index != 0) HorizontalDivider()
                            val details = buildList {
                                if (app.isParent) add(chore.assignee?.name ?: "Anyone")
                                if (chore.status == "sent_back") chore.reviewNote?.let { add("Sent back: $it") }
                                chore.dueAt?.let { add("Due ${featureDate(it)}") }
                            }.ifEmpty { listOf("Any time") }.joinToString(" · ")
                            FeatureRow(chore.title, details) {
                                Column(horizontalAlignment = Alignment.End) {
                                    Text(money(chore.price), style = MaterialTheme.typography.titleMedium)
                                    when {
                                        label == "Needs review" -> TextButton(onClick = { selectedId = chore.id; page = "review" }) { Text("Review") }
                                        label == "To do" -> TextButton(onClick = { selectedId = chore.id; page = "submit" }) { Text("Done?") }
                                        label == "Up for grabs" -> TextButton(enabled = !action.busy, onClick = {
                                            scope.launch {
                                                action.run {
                                                    app.api.run("claim_chore", "family_id" to family, "occurrence_id" to chore.id)
                                                    data = app.api.call("chores", "family_id" to family)
                                                }
                                            }
                                        }) { Text("Claim") }
                                        else -> Text(when (chore.status) {
                                            "approved" -> "Paid"
                                            "sent_back" -> "Sent back"
                                            "submitted" -> "Sent"
                                            "claimed" -> "Claimed"
                                            else -> "Open"
                                        }, style = MaterialTheme.typography.labelMedium)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            if (app.isParent && !data?.templates.isNullOrEmpty()) {
                Pill("All chores", { page = "templates" }, secondary = true)
            }
            if (action.error != null) TextButton(onClick = { revision++ }) { Text("Reload chores") }
        }
    }
}

@Composable
private fun CreateChore(app: AppModel, back: () -> Unit) {
    val context = LocalContext.current
    val action = remember { FeatureAction() }
    val zone = remember(app.home?.family?.timezone) {
        runCatching { ZoneId.of(app.home?.family?.timezone ?: "UTC") }.getOrDefault(ZoneId.systemDefault())
    }
    var title by remember { mutableStateOf("") }
    var price by remember { mutableStateOf("") }
    var repeat by remember { mutableStateOf("once") }
    var assignee by remember { mutableStateOf<String?>(null) }
    var days by remember { mutableStateOf(emptySet<Int>()) }
    var hasDue by remember { mutableStateOf(false) }
    var dueDate by remember { mutableStateOf(LocalDate.now(zone)) }
    var dueTime by remember { mutableStateOf(LocalTime.now(zone).withSecond(0).withNano(0)) }
    val cents = decimalCents(price)
    val people: List<Pair<String?, String>> = listOf(null to "Anyone can claim") +
        app.home?.members.orEmpty().filter { it.role == Role.KID }
            .map { it.membershipId to it.displayName }
    FeaturePage("New chore", back, action) {
        FeatureInput(title, { title = it }, "What")
        FeatureInput(price, { price = it }, "Pays", KeyboardType.Decimal)
        FeaturePicker("Who", assignee, people) { assignee = it }
        FeaturePicker("Repeats", repeat, listOf("once" to "Once", "daily" to "Daily", "weekly" to "Weekly")) { repeat = it }
        if (repeat == "weekly") Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
            weekdays.forEachIndexed { day, name ->
                FilterChip(
                    selected = day in days,
                    onClick = { days = if (day in days) days - day else days + day },
                    label = { Text(name.take(1)) },
                    modifier = Modifier.semantics { contentDescription = name },
                )
            }
        }
        FeatureRow(if (repeat == "once") "Due date" else "Due time") {
            Switch(hasDue, { hasDue = it })
        }
        if (hasDue) {
            if (repeat == "once") OutlinedButton(onClick = {
                DatePickerDialog(context, { _, year, month, day -> dueDate = LocalDate.of(year, month + 1, day) },
                    dueDate.year, dueDate.monthValue - 1, dueDate.dayOfMonth).show()
            }) { Text(dueDate.format(DateTimeFormatter.ofPattern("MMM d, yyyy"))) }
            OutlinedButton(onClick = {
                TimePickerDialog(context, { _, hour, minute -> dueTime = LocalTime.of(hour, minute) },
                    dueTime.hour, dueTime.minute, android.text.format.DateFormat.is24HourFormat(context)).show()
            }) { Text(dueTime.format(DateTimeFormatter.ofPattern("h:mm a"))) }
        }
        FeatureButton("Post chore", action, title.isNotBlank() && cents != null && cents > 0 &&
            (repeat != "weekly" || days.isNotEmpty())) {
            app.api.run("create_chore", "family_id" to app.familyId, "title" to title.trim(), "price_cents" to cents,
                "repeat" to repeat, "days_of_week" to days.sorted().takeIf { repeat == "weekly" },
                "assignee_id" to assignee, "due_on" to dueDate.toString().takeIf { hasDue && repeat == "once" },
                "due_time" to dueTime.format(DateTimeFormatter.ofPattern("HH:mm")).takeIf { hasDue })
            back()
        }
    }
}

@Composable
private fun ReviewChore(app: AppModel, chore: ChoreOccurrenceUi, back: () -> Unit) {
    val action = remember { FeatureAction() }
    val photoAction = remember { FeatureAction() }
    val intent = rememberSaveable(chore.id) { newIdempotencyKey() }
    var sendingBack by remember { mutableStateOf(false) }
    var note by remember { mutableStateOf("") }
    var photo by remember { mutableStateOf<Bitmap?>(null) }
    var photoRevision by remember { mutableIntStateOf(0) }
    LaunchedEffect(photoRevision) {
        if (chore.hasPhoto) photoAction.run {
            val bytes = app.api.photo(app.familyId, chore.id)
            photo = withContext(Dispatchers.Default) { BitmapFactory.decodeByteArray(bytes, 0, bytes.size) }
                ?: error("Couldn’t open this photo.")
        }
    }
    FeaturePage(chore.title, back, action) {
        Text("${chore.assignee?.name.orEmpty()} · ${money(chore.price)}")
        if (photoAction.busy) CircularProgressIndicator()
        photoAction.error?.let {
            Text(it, color = MaterialTheme.colorScheme.error)
            TextButton(onClick = { photoRevision++ }) { Text("Reload photo") }
        }
        photo?.let { ChorePhoto(it) }
        chore.submitNote?.let { Panel { FeatureRow("Note", it) } }
        if (sendingBack) {
            FeatureInput(note, { note = it }, "What needs fixing?")
            FeatureButton("Send back", action) {
                app.api.run("send_back_chore", "family_id" to app.familyId, "occurrence_id" to chore.id,
                    "note" to note.trim().ifEmpty { null })
                back()
            }
            TextButton(onClick = { sendingBack = false }, enabled = !action.busy) { Text("Cancel") }
        } else {
            FeatureButton("Approve and pay ${money(chore.price)}", action) {
                val member = app.current ?: return@FeatureButton
                val done = app.pins.withPin(member.membershipId, "Pay ${chore.assignee?.name.orEmpty()} ${money(chore.price)}") { pin ->
                    app.api.run("approve_chore", "family_id" to member.familyId, "occurrence_id" to chore.id,
                        "pin" to pin, "idempotency_key" to intent)
                    true
                }
                if (done == true) {
                    app.refresh()
                    back()
                }
            }
            Pill("Send back", { sendingBack = true }, secondary = true, enabled = !action.busy)
        }
    }
}

@Composable
private fun SubmitChore(app: AppModel, chore: ChoreOccurrenceUi, back: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val action = remember { FeatureAction() }
    var bitmap by remember { mutableStateOf<Bitmap?>(null) }
    var uploadedPath by remember { mutableStateOf<String?>(null) }
    var note by remember { mutableStateOf("") }
    val captureDirectory = remember { File(context.cacheDir, "chore-camera") }
    val authority = context.packageName + ".chore-photos"
    var pendingCapture by rememberSaveable { mutableStateOf<String?>(null) }
    suspend fun loadPhoto(uri: Uri) {
        bitmap = withContext(Dispatchers.IO) { readChorePhoto(context, uri) }
        uploadedPath = null
    }
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        if (uri != null) scope.launch { action.run { loadPhoto(uri) } }
    }
    val camera = rememberLauncherForActivityResult(ActivityResultContracts.TakePicture()) { saved ->
        val file = pendingCapture?.let { File(captureDirectory, it) }
        pendingCapture = null
        if (file != null) scope.launch {
            try {
                if (saved) action.run { loadPhoto(FileProvider.getUriForFile(context, authority, file)) }
            } finally {
                file.delete()
            }
        }
    }
    fun openCamera() {
        runCatching {
            captureDirectory.mkdirs()
            val file = File.createTempFile("photo-", ".jpg", captureDirectory)
            pendingCapture = file.name
            camera.launch(FileProvider.getUriForFile(context, authority, file))
        }.onFailure {
            pendingCapture?.let { File(captureDirectory, it).delete() }
            pendingCapture = null
            action.error = "Couldn’t open the camera."
        }
    }
    val cameraPermission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        if (granted) openCamera() else action.error = "Allow camera access to take a photo."
    }
    FeaturePage(chore.title, back, action) {
        Text("Earn ${money(chore.price)} when a parent approves.")
        Text("Photo", style = MaterialTheme.typography.titleMedium)
        val selected = bitmap
        if (selected != null) {
            ChorePhoto(selected)
            TextButton(enabled = !action.busy, onClick = { bitmap = null; uploadedPath = null }) { Text("Remove photo") }
        } else {
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                if (context.packageManager.hasSystemFeature(PackageManager.FEATURE_CAMERA_ANY)) {
                    OutlinedButton(enabled = !action.busy, onClick = {
                        val permission = android.Manifest.permission.CAMERA
                        if (ContextCompat.checkSelfPermission(context, permission) == PackageManager.PERMISSION_GRANTED) {
                            openCamera()
                        } else {
                            cameraPermission.launch(permission)
                        }
                    }) { Text("Camera") }
                }
                OutlinedButton(enabled = !action.busy, onClick = {
                    picker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly))
                }) { Text("Library") }
            }
        }
        OutlinedTextField(note, { note = it }, Modifier.fillMaxWidth(),
            label = { Text("Note") }, placeholder = { Text("Anything to add?") },
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Text))
        FeatureButton("Send for approval", action) {
            if (selected != null && uploadedPath == null) {
                val jpeg = withContext(Dispatchers.Default) {
                    ByteArrayOutputStream().use {
                        check(selected.compress(Bitmap.CompressFormat.JPEG, 80, it)) { "Couldn’t prepare this photo." }
                        it.toByteArray()
                    }
                }
                uploadedPath = app.api.uploadPhoto(app.familyId, chore.id, jpeg, "image/jpeg")
            }
            app.api.run("submit_chore", "family_id" to app.familyId, "occurrence_id" to chore.id,
                "photo_path" to uploadedPath, "note" to note.trim().ifEmpty { null })
            back()
        }
    }
}

private fun readChorePhoto(context: Context, uri: Uri): Bitmap {
    val resolver = context.contentResolver
    if (Build.VERSION.SDK_INT >= 28) {
        return ImageDecoder.decodeBitmap(ImageDecoder.createSource(resolver, uri)) { decoder, info, _ ->
            decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
            val longest = maxOf(info.size.width, info.size.height)
            decoder.setTargetSampleSize(((longest - 1) / 2000 + 1).coerceAtLeast(1))
        }
    }
    val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    resolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, options) }
    options.inSampleSize = ((maxOf(options.outWidth, options.outHeight) - 1) / 2000 + 1).coerceAtLeast(1)
    options.inJustDecodeBounds = false
    return resolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, options) }
        ?: error("Couldn’t open this photo.")
}

@Composable
private fun ChorePhoto(image: Bitmap) {
    Image(image.asImageBitmap(), "Chore photo",
        Modifier.fillMaxWidth().heightIn(max = 340.dp).clip(RoundedCornerShape(20.dp)),
        contentScale = ContentScale.Fit)
}
