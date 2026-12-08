package com.jiayangchen.kinomy

import android.content.Intent
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import java.time.Instant
import java.time.OffsetDateTime
import java.time.ZoneId
import java.util.UUID
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonObject

@Serializable
private data class KidsUi(val kids: List<KidUi>)

@Serializable
private data class KidUi(
    @SerialName("membership_id") val id: String,
    @SerialName("display_name") val name: String,
    val handle: String,
    @SerialName("cash_cents") val cash: Long,
    @SerialName("savings_cents") val savings: Long,
    @SerialName("sent_today_cents") val sentToday: Long,
    val frozen: Boolean,
    @SerialName("daily_send_limit_cents") val limit: Long? = null,
    @SerialName("pin_locked_until") val lockUntil: String? = null,
    val allowance: AllowanceUi? = null,
)

@Serializable
private data class AllowanceUi(
    @SerialName("amount_cents") val amount: Long,
    val frequency: String,
    val weekday: Int? = null,
    @SerialName("day_of_month") val monthDay: Int? = null,
    @SerialName("next_run_on") val nextRun: String,
)

@Serializable
private data class InviteUi(val token: String, @SerialName("expires_at") val expires: String)

@Serializable
private data class LoginCodeUi(val code: String, @SerialName("expires_at") val expires: String)

@Composable
fun MeScreen(app: AppModel) {
    val me = app.current ?: return
    key(app.familyId) {
        val action = remember { FeatureAction() }
        val scope = rememberCoroutineScope()
        var page by remember { mutableStateOf("me") }
        var confirmSignOut by remember { mutableStateOf(false) }
        var biometricOn by remember { mutableStateOf(app.pins.hasBiometrics(me.membershipId)) }
        when (page) {
            "kids" -> KidsScreen(app) { page = "me" }
            "invite" -> InviteScreen(app, "parent") { page = "me" }
            "settings" -> FamilySettings(app) { page = "me" }
            "pin" -> ChangePin(app) {
                biometricOn = app.pins.hasBiometrics(me.membershipId)
                page = "me"
            }
            else -> FeaturePage(me.displayName, action = action) {
                Text("$" + me.handle + " · " + me.familyName + " family",
                    style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
                Text(if (app.isParent) "Parent" else "Kid", color = MaterialTheme.colorScheme.primary)
                if (app.isParent) {
                    Text("Family", style = MaterialTheme.typography.titleMedium)
                    Panel {
                        Column {
                            SettingsLink("Kids", "Allowance, limits, accounts") { page = "kids" }
                            SettingsLink("Invite a parent", "Share a one-time invite") { page = "invite" }
                            SettingsLink("Family settings", "Name, time zone and savings interest") { page = "settings" }
                        }
                    }
                }
                Text("Security", style = MaterialTheme.typography.titleMedium)
                val biometricSupported = remember(app.pins) { app.pins.biometricAvailable() }
                Panel {
                    Column {
                        if (biometricSupported) FeatureRow("Use biometrics", "Instead of typing your PIN") {
                            Switch(checked = biometricOn, enabled = !action.busy, onCheckedChange = { enabled ->
                                scope.launch {
                                    action.run {
                                        if (enabled) {
                                            val pin = app.pins.withPin(me.membershipId, "Enter your PIN") { entered ->
                                                app.api.run("change_pin", "family_id" to me.familyId,
                                                    "old_pin" to entered, "new_pin" to entered)
                                                entered
                                            }
                                            if (pin != null) {
                                                biometricOn = app.pins.saveBiometrics(me.membershipId, pin)
                                                if (!biometricOn) action.error = "Biometric setup didn’t finish."
                                            }
                                        } else {
                                            app.pins.clearBiometrics(me.membershipId)
                                            biometricOn = false
                                        }
                                    }
                                }
                            })
                        }
                        SettingsLink("Change PIN") { page = "pin" }
                        SettingsLink("Account") { app.showAccount = true }
                    }
                }
                Text("Families", style = MaterialTheme.typography.titleMedium)
                Panel { SettingsLink("Join another family") { app.showJoin = true } }
                Pill("Sign out", { confirmSignOut = true }, Modifier.fillMaxWidth(), secondary = true)
            }
        }
        if (confirmSignOut) AlertDialog(
            onDismissRequest = { confirmSignOut = false },
            title = { Text("Sign out of kinomy?") },
            confirmButton = {
                TextButton(onClick = {
                    confirmSignOut = false
                    scope.launch { action.run { app.signOut() } }
                }) { Text("Sign out") }
            },
            dismissButton = { TextButton(onClick = { confirmSignOut = false }) { Text("Cancel") } },
        )
    }
}

@Composable
private fun SettingsLink(title: String, subtitle: String? = null, click: () -> Unit) {
    Box(Modifier.fillMaxWidth().clickable(onClick = click).padding(vertical = 10.dp)) {
        FeatureRow(title, subtitle) { Text("›", color = MaterialTheme.colorScheme.onSurfaceVariant) }
    }
}

@Composable
private fun FamilySettings(app: AppModel, back: () -> Unit) {
    val family = app.home?.family
    val action = remember { FeatureAction() }
    var name by remember(family) { mutableStateOf(family?.name.orEmpty()) }
    var rate by remember(family) { mutableStateOf(centsInput(family?.savingsRateBps?.toLong())) }
    var timezone by remember(family) { mutableStateOf(family?.timezone.orEmpty()) }
    val zones = remember { ZoneId.getAvailableZoneIds() }
    val bps = decimalCents(rate)?.takeIf { it <= 10_000 }
    FeaturePage("Family settings", back, action) {
        FeatureInput(name, { name = it }, "Family name")
        FeatureInput(timezone, { timezone = it }, "Time zone (e.g. America/Chicago)")
        if (timezone.isNotBlank() && timezone.trim() !in zones && timezone.trim() != "UTC") {
            Text("Enter an IANA time zone such as America/Chicago or UTC.", color = MaterialTheme.colorScheme.error)
        }
        FeatureInput(rate, { rate = it }, "Savings interest (% a year)", KeyboardType.Decimal)
        Text("Interest is pretend money from the family bank, paid monthly into each kid's Savings.")
        FeatureButton("Save", action, name.isNotBlank() && bps != null &&
            (timezone.trim() in zones || timezone.trim() == "UTC")) {
            app.api.run("update_family", "family_id" to app.familyId, "name" to name.trim(),
                "timezone" to timezone.trim(), "savings_rate_bps" to bps)
            app.refreshFamilyMetadata()
            back()
        }
    }
}

@Composable
private fun ChangePin(app: AppModel, back: () -> Unit) {
    val me = app.current ?: return
    val action = remember { FeatureAction() }
    var newPin by remember { mutableStateOf<String?>(null) }
    var confirmation by remember { mutableStateOf<String?>(null) }
    var mismatch by remember { mutableStateOf<String?>(null) }
    var revision by remember { mutableIntStateOf(0) }
    FeaturePage("Change PIN", back, action) {
        val candidate = confirmation
        if (candidate == null) {
            PinPad(if (newPin == null) "New PIN" else "Type it again", mismatch, revision, !action.busy) { entered ->
                when {
                    newPin == null -> {
                        newPin = entered
                        mismatch = null
                    }
                    newPin == entered -> confirmation = entered
                    else -> {
                        newPin = null
                        mismatch = "Those didn't match."
                    }
                }
                revision++
            }
        } else {
            Text("Enter your current PIN to save the new one.")
            FeatureButton("Change PIN", action) {
                val biometrics = app.pins.hasBiometrics(me.membershipId)
                val changed = app.pins.withPin(me.membershipId, "Current PIN") { old ->
                    app.api.run("change_pin", "family_id" to me.familyId, "old_pin" to old, "new_pin" to candidate)
                    true
                }
                if (changed == true) {
                    if (biometrics) app.pins.saveBiometrics(me.membershipId, candidate)
                    back()
                }
            }
            TextButton(enabled = !action.busy, onClick = {
                newPin = null
                confirmation = null
                revision++
            }) { Text("Start over") }
        }
    }
}

@Composable
private fun KidsScreen(app: AppModel, back: () -> Unit) {
    val action = remember { FeatureAction() }
    var kids by remember { mutableStateOf<List<KidUi>?>(null) }
    var activeKid by remember { mutableStateOf<String?>(null) }
    var inviting by remember { mutableStateOf(false) }
    var reload by remember { mutableIntStateOf(0) }
    LaunchedEffect(reload) {
        action.run { kids = app.api.call<KidsUi>("kids", "family_id" to app.familyId).kids }
    }
    val kid = kids?.firstOrNull { it.id == activeKid }
    when {
        inviting -> InviteScreen(app, "kid") { inviting = false; reload++ }
        kid != null -> KidDetail(app, kid, { reload++ }) { activeKid = null; reload++ }
        else -> FeaturePage("Kids", back, action) {
            Pill("Add a kid", { inviting = true }, Modifier.fillMaxWidth())
            if (kids == null && action.busy) CircularProgressIndicator()
            if (kids?.isEmpty() == true) Panel { Text("No kids yet.") }
            kids.orEmpty().forEach {
                Panel {
                    SettingsLink(it.name, "$" + it.handle + " · " + money(it.cash) + if (it.frozen) " · Frozen" else "") {
                        activeKid = it.id
                    }
                }
            }
            if (action.error != null) TextButton(onClick = { reload++ }) { Text("Reload kids") }
        }
    }
}

@Composable
private fun KidDetail(app: AppModel, kid: KidUi, reload: () -> Unit, back: () -> Unit) {
    val action = remember { FeatureAction() }
    val scope = rememberCoroutineScope()
    var page by remember(kid.id) { mutableStateOf("detail") }
    var confirm by remember(kid.id) { mutableStateOf<String?>(null) }
    var message by remember(kid.id) { mutableStateOf<String?>(null) }
    val removalKey = remember(kid.id) { UUID.randomUUID().toString() }
    val familyId = app.familyId
    val adminPath = "/api/families/$familyId/kids/${kid.id}"
    fun close() { page = "detail"; reload() }
    when (page) {
        "allowance" -> AllowanceEditor(app, kid, ::close)
        "limit" -> LimitEditor(app, kid, ::close)
        "login" -> InviteScreen(app, "login", kid, ::close)
        "password" -> PasswordEditor(adminPath, app, kid, ::close)
        else -> FeaturePage(kid.name, back, action) {
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Box(Modifier.weight(1f)) {
                    Panel { FeatureRow(money(kid.cash), "Cash · Sent today ${money(kid.sentToday)}") }
                }
                Box(Modifier.weight(1f)) {
                    Panel { FeatureRow(money(kid.savings), "Savings") }
                }
            }
            Text("Allowance", style = MaterialTheme.typography.titleMedium)
            Panel {
                SettingsLink(kid.allowance?.let { "${money(it.amount)} · ${allowanceSchedule(it)}" } ?: "No allowance",
                    kid.allowance?.let { "Next on ${it.nextRun}" } ?: "Set one up") { page = "allowance" }
            }
            Text("Controls", style = MaterialTheme.typography.titleMedium)
            Panel {
                Column {
                    FeatureRow("Freeze wallet", "Blocks sending; saving still works") {
                        Switch(kid.frozen, enabled = !action.busy, onCheckedChange = { frozen ->
                            scope.launch {
                                action.run {
                                    app.api.run("set_frozen", "family_id" to familyId, "membership_id" to kid.id, "frozen" to frozen)
                                    reload()
                                }
                            }
                        })
                    }
                    SettingsLink("Daily sending limit", kid.limit?.let { money(it) } ?: "No limit") { page = "limit" }
                }
            }
            Text("Account", style = MaterialTheme.typography.titleMedium)
            Panel {
                Column {
                    SettingsLink("Sign-in code", "Show a code ${kid.name} scans to sign in") { page = "login" }
                    SettingsLink("Reset PIN", if (kid.lockUntil != null) "Locked right now" else "They'll pick a new one") { confirm = "Reset PIN" }
                    SettingsLink("Reset password", "Only if they made their own account") { page = "password" }
                    SettingsLink("Sign out everywhere", "Ends every session on every device") { confirm = "Sign out everywhere" }
                }
            }
            message?.let { Text(it) }
            OutlinedButton(enabled = !action.busy, onClick = { confirm = "Remove from family" }) {
                Text("Remove from family", color = MaterialTheme.colorScheme.error)
            }
            Text("Their money returns to the family bank and their account is deleted. Past activity stays, without their name.",
                style = MaterialTheme.typography.bodyMedium)
        }
    }
    confirm?.let { title ->
        AlertDialog(
            onDismissRequest = { confirm = null },
            title = { Text(if (title == "Remove from family") "Remove ${kid.name}?" else title) },
            text = { Text(when (title) {
                "Remove from family" -> "This can't be undone."
                "Reset PIN" -> "${kid.name} will set a new PIN next time."
                else -> "${kid.name} will need to sign in again on every device."
            }) },
            confirmButton = {
                TextButton(onClick = {
                    confirm = null
                    scope.launch {
                        action.run {
                            when (title) {
                                "Reset PIN" -> {
                                    app.api.run("reset_member_pin", "family_id" to familyId, "membership_id" to kid.id)
                                    message = "${kid.name} will set a new PIN next time."
                                    reload()
                                }
                                "Sign out everywhere" -> {
                                    app.api.post<JsonObject>("$adminPath/sign-out-everywhere")
                                    message = "${kid.name} is signed out everywhere."
                                }
                                else -> {
                                    val me = app.current ?: return@run
                                    val removed = app.pins.withPin(me.membershipId, "Remove ${kid.name}") { pin ->
                                        app.api.removeKid(familyId, kid.id, pin, removalKey)
                                        true
                                    }
                                    if (removed == true) {
                                        app.refresh()
                                        back()
                                    }
                                }
                            }
                        }
                    }
                }) { Text(if (title == "Remove from family") "Remove" else title) }
            },
            dismissButton = { TextButton(onClick = { confirm = null }) { Text("Cancel") } },
        )
    }
}

private fun allowanceSchedule(value: AllowanceUi): String {
    val day = weekdays.getOrNull(value.weekday ?: -1) ?: "Friday"
    return when (value.frequency) {
        "monthly" -> "monthly on day ${value.monthDay ?: 1}"
        "biweekly" -> "every other $day"
        else -> "every $day"
    }
}

@Composable
private fun AllowanceEditor(app: AppModel, kid: KidUi, back: () -> Unit) {
    val action = remember { FeatureAction() }
    var amount by remember { mutableStateOf(centsInput(kid.allowance?.amount)) }
    var frequency by remember { mutableStateOf(kid.allowance?.frequency ?: "weekly") }
    var weekday by remember { mutableIntStateOf(kid.allowance?.weekday ?: 5) }
    var monthDay by remember { mutableIntStateOf(kid.allowance?.monthDay ?: 1) }
    val amountCents = decimalCents(amount)
    FeaturePage("Allowance", back, action) {
        Text("Paid automatically from the family bank.")
        FeatureInput(amount, { amount = it }, "Amount", KeyboardType.Decimal)
        FeaturePicker("How often", frequency,
            listOf("weekly" to "Weekly", "biweekly" to "Every 2 weeks", "monthly" to "Monthly")) { frequency = it }
        if (frequency == "monthly") {
            FeaturePicker("Day of month", monthDay, (1..31).map { it to "Day $it" }) { monthDay = it }
            Text("Short months pay on their last day.")
        } else {
            FeaturePicker("Day", weekday, weekdays.mapIndexed { index, day -> index to day }) { weekday = it }
        }
        FeatureButton("Save", action, amountCents != null && amountCents > 0) {
            app.api.run("set_allowance", "family_id" to app.familyId, "kid_id" to kid.id,
                "amount_cents" to amountCents, "frequency" to frequency,
                "weekday" to weekday.takeIf { frequency != "monthly" },
                "day_of_month" to monthDay.takeIf { frequency == "monthly" })
            back()
        }
        if (kid.allowance != null) FeatureButton("Stop allowance", action) {
            app.api.run("stop_allowance", "family_id" to app.familyId, "kid_id" to kid.id)
            back()
        }
    }
}

@Composable
private fun LimitEditor(app: AppModel, kid: KidUi, back: () -> Unit) {
    val action = remember { FeatureAction() }
    var limit by remember { mutableStateOf(centsInput(kid.limit)) }
    val amount = decimalCents(limit)
    FeaturePage("Daily limit", back, action) {
        Text("Most ${kid.name} can pay others per day. Leave at $0 for no limit.")
        FeatureInput(limit, { limit = it }, "Limit", KeyboardType.Decimal)
        FeatureButton("Save", action, limit.isBlank() || amount != null) {
            app.api.run("set_send_limit", "family_id" to app.familyId, "membership_id" to kid.id,
                "limit_cents" to amount?.takeIf { it > 0 })
            back()
        }
    }
}

@Composable
private fun PasswordEditor(path: String, app: AppModel, kid: KidUi, back: () -> Unit) {
    val action = remember { FeatureAction() }
    var password by remember { mutableStateOf("") }
    FeaturePage("New password", back, action) {
        Text("${kid.name} will be signed out everywhere and use this to sign in.")
        FeatureInput(password, { password = it }, "At least 8 characters", KeyboardType.Password, secure = true)
        FeatureButton("Set password", action, password.length in 8..128) {
            app.api.post<JsonObject>("$path/password", true, "password" to password)
            back()
        }
    }
}

@Composable
private fun InviteScreen(app: AppModel, kind: String, kid: KidUi? = null, back: () -> Unit) {
    val context = LocalContext.current
    val action = remember { FeatureAction() }
    var link by remember { mutableStateOf<String?>(null) }
    var expiry by remember { mutableStateOf<Instant?>(null) }
    var secondsLeft by remember { mutableLongStateOf(0) }
    suspend fun create() {
        if (kind == "login" && kid != null) {
            val code = app.api.call<LoginCodeUi>("create_kid_login_code", "family_id" to app.familyId, "kid_id" to kid.id)
            expiry = OffsetDateTime.parse(code.expires).toInstant()
            link = "kinomy://kid-login?code=${code.code}"
        } else {
            val invite = app.api.call<InviteUi>("create_invite", "family_id" to app.familyId, "kind" to kind)
            expiry = OffsetDateTime.parse(invite.expires).toInstant()
            link = "kinomy://join?token=${invite.token}"
        }
        secondsLeft = (expiry?.epochSecond ?: 0) - Instant.now().epochSecond
    }
    LaunchedEffect(Unit) { action.run { create() } }
    LaunchedEffect(expiry) {
        val until = expiry ?: return@LaunchedEffect
        while (secondsLeft > 0) {
            delay(1000)
            secondsLeft = until.epochSecond - Instant.now().epochSecond
        }
    }
    FeaturePage(when (kind) {
        "login" -> "Sign in ${kid?.name.orEmpty()}"
        "kid" -> "Add a kid"
        else -> "Invite a parent"
    }, back, action) {
        if (link == null && action.busy) CircularProgressIndicator(Modifier.align(Alignment.CenterHorizontally))
        link?.let { value ->
            if (secondsLeft > 0) Box(Modifier.align(Alignment.CenterHorizontally)) { QrImage(value) }
            val remaining = when {
                secondsLeft <= 0 -> "Expired"
                secondsLeft >= 86_400 -> "Expires in ${(secondsLeft + 86_399) / 86_400} days"
                secondsLeft >= 3600 -> "Expires in ${(secondsLeft + 3599) / 3600} hours"
                else -> "Expires in %d:%02d".format(java.util.Locale.ROOT, secondsLeft / 60, secondsLeft % 60)
            }
            Text(remaining, modifier = Modifier.align(Alignment.CenterHorizontally),
                color = if (secondsLeft > 0) MaterialTheme.colorScheme.onSurfaceVariant else MaterialTheme.colorScheme.error)
            Text(when (kind) {
                "login" -> "On ${kid?.name}'s phone, tap “I'm a kid: scan” and point it here. Works once."
                "kid" -> "On your kid's phone, tap “I'm a kid: scan.” They pick their name, \$handle and PIN. Works once."
                else -> "Send this to the other parent. It works once."
            })
            if (secondsLeft > 0) Pill("Share link", {
                val target = BuildConfig.API_BASE_URL.trimEnd('/') + "/" + value.removePrefix("kinomy://")
                context.startActivity(Intent.createChooser(Intent(Intent.ACTION_SEND).apply {
                    type = "text/plain"
                    putExtra(Intent.EXTRA_TEXT, target)
                }, null))
            }, Modifier.fillMaxWidth(), secondary = true)
        }
        FeatureButton(if (link == null) "Create code" else "New code", action) { create() }
    }
}
