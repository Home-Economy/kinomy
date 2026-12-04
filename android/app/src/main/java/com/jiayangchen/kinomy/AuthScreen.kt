package com.jiayangchen.kinomy

import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

@Composable
fun AuthScreen(app: AppModel) {
    val flow = remember(app) { AuthFlow(app) }
    val scope = rememberCoroutineScope()
    var kidScan by rememberSaveable { mutableStateOf(false) }
    var scanning by rememberSaveable { mutableStateOf(false) }
    var setupToken by rememberSaveable { mutableStateOf(app.pendingInvite) }
    var deferred by rememberSaveable { mutableStateOf<String?>(null) }
    var typed by rememberSaveable { mutableStateOf("") }
    var scanError by remember { mutableStateOf<String?>(null) }

    fun handle(value: String) {
        scanError = null
        val raw = value.trim()
        scope.launch {
            flow.run {
                when (val link = KinomyLink.parse(raw)) {
                    is KinomyLink.Invite -> {
                        app.receiveLink(link)
                        setupToken = link.value
                    }
                    is KinomyLink.KidLogin -> flow.signInKid(link.value)
                    is KinomyLink.PayCode -> scanError = "That's not a kinomy code."
                    null -> {
                        if (!KinomyLink.isCode(raw)) {
                            scanError = "That's not a kinomy code."
                        } else {
                            try {
                                flow.signInKid(raw)
                            } catch (error: ApiError) {
                                if (error.code != "login_code_invalid") throw error
                                app.receiveLink(KinomyLink.Invite(raw))
                                setupToken = raw
                            }
                        }
                    }
                }
            }
        }
    }

    LaunchedEffect(app.pendingInvite) {
        app.pendingInvite?.takeIf { it != deferred }?.let { setupToken = it }
    }
    LaunchedEffect(app.pendingKidLogin) {
        val code = app.pendingKidLogin ?: return@LaunchedEffect
        kidScan = true
        flow.run { flow.signInKid(code) }
        app.clearKidLogin()
    }

    when {
        scanning -> ScannerScreen(
            onResult = { scanning = false; handle(it) },
            onClose = { scanning = false },
        )
        setupToken != null -> key(setupToken) {
            val token = requireNotNull(setupToken)
            KidSetup(
                app = app,
                flow = flow,
                token = token,
                close = {
                    app.clearInvite()
                    setupToken = null
                    kidScan = true
                },
                defer = {
                    deferred = token
                    setupToken = null
                    kidScan = false
                },
            )
        }
        kidScan -> FeaturePage("Scan your parent's code", back = { kidScan = false }) {
            Text("New to kinomy? Your parent taps Me → Kids → +. Already set up? They open your name → Sign-in code.", color = Cobalt.Muted)
            Pill("Scan QR code", { scanning = true }, secondary = true, enabled = !flow.working)
            Field(typed, { typed = it }, "Or paste the code")
            ErrorText(scanError ?: flow.error)
            Pill(if (flow.working) "Signing in…" else "Continue", { handle(typed) },
                enabled = !flow.working && typed.isNotBlank())
        }
        flow.step == AuthFlow.Step.START -> Screen("") {
            Bo()
            Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) { Display("kinomy", 42) }
            Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
                Text("Your family's money, for real.", color = Cobalt.Muted)
            }
            if (flow.googleEnabled) {
                Pill("Continue with Google", { scope.launch { flow.run { flow.google() } } },
                    secondary = true, enabled = !flow.working)
            }
            flow.identifierLabel?.let { label ->
                Field(flow.identifier, { flow.identifier = it }, label,
                    keyboardOptions = KeyboardOptions(keyboardType = if (label == "Email") KeyboardType.Email else KeyboardType.Text))
                Pill("Continue", { scope.launch { flow.run { flow.start() } } },
                    enabled = !flow.working && flow.identifier.isNotBlank())
            }
            ErrorText(flow.error)
            Pill("I'm a kid: scan", { kidScan = true }, secondary = true)
            Text("Your parent shows a code on their phone (Me → Kids).", color = Cobalt.Muted)
        }
        else -> key(flow.step) { AuthStep(flow) }
    }
}

@Composable
private fun AuthStep(flow: AuthFlow) {
    val step = flow.step
    var value by remember { mutableStateOf("") }
    val scope = rememberCoroutineScope()
    val password = step in setOf(AuthFlow.Step.PASSWORD, AuthFlow.Step.SIGNUP_PASSWORD, AuthFlow.Step.RESET_PASSWORD)
    val legal = step == AuthFlow.Step.SIGNUP_LEGAL
    FeaturePage(step.title, back = { if (!flow.working) flow.startOver() }) {
        if (flow.identifier.isNotBlank()) Text(flow.identifier, color = Cobalt.Muted)
        if (!legal) {
            Field(value, { value = it }, step.label, password = password, keyboardOptions = KeyboardOptions(
                keyboardType = when {
                    password -> KeyboardType.Password
                    step == AuthFlow.Step.SIGNUP_EMAIL -> KeyboardType.Email
                    step == AuthFlow.Step.VERIFY_EMAIL || step == AuthFlow.Step.VERIFY_PHONE ||
                        step == AuthFlow.Step.RESET_CODE -> KeyboardType.Number
                    step == AuthFlow.Step.SIGNUP_PHONE -> KeyboardType.Phone
                    else -> KeyboardType.Text
                },
            ))
        }
        ErrorText(flow.error)
        Pill(if (legal) "Accept and continue" else "Continue", { scope.launch { flow.run { flow.submit(value) } } },
            enabled = !flow.working && (legal || value.isNotBlank()))
        if (step == AuthFlow.Step.PASSWORD && flow.canReset) {
            TextButton(onClick = { scope.launch { flow.run { flow.resetPassword() } } }, enabled = !flow.working) {
                Text("Forgot password?")
            }
        }
        if (step == AuthFlow.Step.VERIFY_EMAIL || step == AuthFlow.Step.VERIFY_PHONE) {
            TextButton(onClick = { scope.launch { flow.run { flow.resendVerification() } } }, enabled = !flow.working) {
                Text("Resend code")
            }
        }
    }
}

@Composable
private fun KidSetup(app: AppModel, flow: AuthFlow, token: String, close: () -> Unit, defer: () -> Unit) {
    val scope = rememberCoroutineScope()
    var preview by remember { mutableStateOf<InvitePreview?>(null) }
    var loadError by remember { mutableStateOf<String?>(null) }
    var name by rememberSaveable { mutableStateOf("") }
    var handle by rememberSaveable { mutableStateOf("") }
    LaunchedEffect(token) {
        try {
            preview = app.api.post<InvitePreview>("/auth/invite-preview", false, "token" to token)
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            loadError = error.message ?: "That code isn't valid."
        }
    }
    val invite = preview
    when {
        invite == null && loadError == null -> LoadingScreen()
        invite == null -> FeaturePage("Can't use this code", back = close) {
            ErrorText(loadError)
            Pill("Scan again", close)
        }
        invite.kind != "kid" -> FeaturePage("Invite to the ${invite.familyName} family", back = close) {
            Text("This code is for a parent. Create your account first, then you'll join the family.")
            Pill("Create my account", defer)
        }
        else -> FeaturePage("Join the ${invite.familyName} family", back = { if (!flow.working) close() }) {
            Bo(90)
            Text("Pick how your family sees you. You'll choose a PIN next.", color = Cobalt.Muted)
            Field(name, { name = it.take(40) }, "Your name")
            HandleInput(handle) { handle = it }
            ErrorText(flow.error)
            Pill("Join", { scope.launch { flow.run { flow.signUpKid(token, name, handle) } } },
                enabled = !flow.working && name.isNotBlank() && validHandle(handle))
        }
    }
}

@Composable
fun Bo(size: Int = 128) {
    Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
        Image(painterResource(R.drawable.bo), "Bo the bull", Modifier.size(size.dp))
    }
}

@Composable
fun LoadingScreen() {
    Box(Modifier.fillMaxWidth().size(180.dp), contentAlignment = Alignment.Center) {
        CircularProgressIndicator()
    }
}

fun validHandle(value: String) = Regex("[a-z0-9_]{3,20}").matches(value)

@Composable
fun HandleInput(value: String, onChange: (String) -> Unit) {
    Field(value, { raw ->
        onChange(raw.lowercase(java.util.Locale.ROOT).filter { it in 'a'..'z' || it in '0'..'9' || it == '_' }.take(20))
    }, "Handle ($)")
    Text("Your family pays you at $${value.ifEmpty { "yourname" }}.", color = Cobalt.Muted)
}
