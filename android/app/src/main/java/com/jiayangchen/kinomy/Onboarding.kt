package com.jiayangchen.kinomy

import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import java.time.ZoneId

@Composable
fun FamilyStart(app: AppModel) {
    var create by rememberSaveable { mutableStateOf(false) }
    val action = remember { FeatureAction() }
    val scope = rememberCoroutineScope()
    if (create) {
        CreateFamily(app) { create = false }
        return
    }
    Screen("") {
        Bo(140)
        Display("Welcome to kinomy")
        Text("Parents run the family bank. Kids earn, save and pay with pretend money that works like the real thing.",
            color = Cobalt.Muted)
        Pill("Join with a code", { app.showJoin = true })
        Pill("I'm a parent — start a family", { create = true }, secondary = true)
        TextButton(onClick = { scope.launch { action.run { app.signOut() } } }, enabled = !action.busy) {
            Text("Sign out")
        }
        ErrorText(action.error)
    }
}

@Composable
private fun CreateFamily(app: AppModel, close: () -> Unit) {
    val action = remember { FeatureAction() }
    var family by rememberSaveable { mutableStateOf("") }
    var name by rememberSaveable { mutableStateOf("") }
    var handle by rememberSaveable { mutableStateOf("") }
    FeaturePage("Start a family", back = { if (!action.busy) close() }, action = action) {
        Field(family, { family = it.take(40) }, "Family name")
        Field(name, { name = it.take(40) }, "Your name")
        HandleInput(handle) { handle = it }
        FeatureButton("Create family", action, family.isNotBlank() && name.isNotBlank() && validHandle(handle)) {
            val created = app.api.call<CreatedFamily>("create_family", "name" to family.trim(),
                "display_name" to name.trim(), "handle" to handle, "timezone" to ZoneId.systemDefault().id)
            app.didJoin(created.familyId)
        }
    }
}

@Composable
fun JoinFamily(app: AppModel) {
    val action = remember { FeatureAction() }
    var typed by rememberSaveable { mutableStateOf("") }
    var token by rememberSaveable { mutableStateOf(app.pendingInvite) }
    var scanning by rememberSaveable { mutableStateOf(false) }
    var name by rememberSaveable { mutableStateOf("") }
    var handle by rememberSaveable { mutableStateOf("") }
    var scanError by rememberSaveable { mutableStateOf<String?>(null) }
    LaunchedEffect(app.pendingInvite) { app.pendingInvite?.let { token = it } }

    fun close() {
        if (action.busy) return
        app.clearInvite()
        app.showJoin = false
    }

    fun accept(raw: String) {
        val link = KinomyLink.parse(raw)
        val invite = (link as? KinomyLink.Invite)?.value
            ?: raw.trim().takeIf { KinomyLink.isCode(it) }
        if (invite == null) {
            scanError = "That's not a kinomy invite code."
        } else {
            app.receiveLink(KinomyLink.Invite(invite))
            token = invite
            scanError = null
        }
    }

    if (scanning) {
        ScannerScreen({ scanning = false; accept(it) }, { scanning = false })
        return
    }

    val invite = token
    if (invite == null) {
        FeaturePage("Scan the code", back = ::close, action = action) {
            Text("Ask a parent to open Me → Invite on their phone.", color = Cobalt.Muted)
            Pill("Scan QR code", { scanning = true }, secondary = true)
            Field(typed, { typed = it }, "Or paste the code")
            ErrorText(scanError)
            Pill("Continue", { accept(typed) }, enabled = typed.isNotBlank())
        }
    } else {
        FeaturePage("Join your family", back = ::close, action = action) {
            Text("Pick how your family sees you.", color = Cobalt.Muted)
            Field(name, { name = it.take(40) }, "Your name")
            HandleInput(handle) { handle = it }
            FeatureButton("Join", action, name.isNotBlank() && validHandle(handle)) {
                try {
                    val joined = app.api.call<Joined>("redeem_invite", "token" to invite,
                        "display_name" to name.trim(), "handle" to handle)
                    app.didJoin(joined.familyId)
                } catch (error: ApiError) {
                    if (error.code in setOf("invite_expired", "invite_used", "invite_invalid", "already_member")) {
                        app.clearInvite()
                        token = null
                        typed = ""
                    }
                    throw error
                }
            }
        }
    }
}

@Composable
fun SetPinScreen(app: AppModel) {
    val member = app.current ?: return
    val scope = rememberCoroutineScope()
    var first by remember { mutableStateOf<String?>(null) }
    var biometricPin by remember { mutableStateOf<String?>(null) }
    var error by remember { mutableStateOf<String?>(null) }
    var reset by remember { mutableIntStateOf(0) }
    var busy by remember { mutableStateOf(false) }
    val offer = biometricPin

    if (offer != null) {
        Screen("Use biometrics?") {
            Text("Skip typing your PIN when you send money. You can change this in Me.", color = Cobalt.Muted)
            ErrorText(error)
            Pill("Turn on biometrics", {
                scope.launch {
                    busy = true
                    try {
                        if (app.pins.saveBiometrics(member.membershipId, offer)) {
                            app.bootstrap()
                        } else {
                            error = "Couldn't turn on biometrics. Try again or continue with your PIN."
                        }
                    } finally {
                        busy = false
                    }
                }
            }, enabled = !busy)
            Pill("Not now", { scope.launch { app.bootstrap() } }, secondary = true, enabled = !busy)
        }
    } else {
        Screen("") {
            if (first == null) {
                Text("You'll use it to send money in ${member.familyName}.", color = Cobalt.Muted)
            }
            PinPad(if (first == null) "Create your PIN" else "Type it again", error, reset, !busy) { pin ->
                val original = first
                when {
                    original == null -> {
                        first = pin
                        error = null
                        reset++
                    }
                    original != pin -> {
                        first = null
                        error = "Those didn't match. Start over."
                        reset++
                    }
                    else -> scope.launch {
                        busy = true
                        try {
                            app.api.run("set_pin", "family_id" to member.familyId, "pin" to pin)
                            if (app.pins.biometricAvailable()) biometricPin = pin else app.bootstrap()
                        } catch (failure: CancellationException) {
                            throw failure
                        } catch (failure: ApiError) {
                            if (failure.code == "pin_already_set") {
                                app.bootstrap()
                            } else {
                                error = failure.message
                                first = null
                                reset++
                            }
                        } catch (failure: Exception) {
                            error = failure.message ?: "Something went wrong."
                            first = null
                            reset++
                        } finally {
                            busy = false
                        }
                    }
                }
            }
            if (app.memberships.size > 1) {
                FeaturePicker("Family", app.familyId, app.memberships.map { it.familyId to it.familyName }) {
                    if (!busy) scope.launch { app.switchFamily(it) }
                }
            }
        }
    }
}
