package com.jiayangchen.kinomy

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.clerk.api.Clerk
import com.clerk.api.auth.types.MfaType
import com.clerk.api.auth.types.VerificationType
import com.clerk.api.network.model.error.ClerkErrorResponse
import com.clerk.api.network.serialization.ClerkResult
import com.clerk.api.network.serialization.errorMessage
import com.clerk.api.signin.SignIn
import com.clerk.api.signin.resetPassword
import com.clerk.api.signin.sendMfaEmailCode
import com.clerk.api.signin.sendMfaPhoneCode
import com.clerk.api.signin.sendResetPasswordEmailCode
import com.clerk.api.signin.sendResetPasswordPhoneCode
import com.clerk.api.signin.verifyCode
import com.clerk.api.signin.verifyMfaCode
import com.clerk.api.signin.verifyWithPassword
import com.clerk.api.signup.SignUp
import com.clerk.api.signup.sendEmailCode
import com.clerk.api.signup.sendPhoneCode
import com.clerk.api.signup.update
import com.clerk.api.signup.verifyCode
import com.clerk.api.sso.OAuthProvider
import com.clerk.api.sso.OAuthResult
import kotlinx.coroutines.CancellationException

internal class ClerkFailure(val code: String?, message: String) : Exception(message)

internal fun <T : Any> ClerkResult<T, ClerkErrorResponse>.requireValue(): T = when (this) {
    is ClerkResult.Success -> value
    is ClerkResult.Failure -> throw ClerkFailure(error?.errors?.firstOrNull()?.code, errorMessage)
}

internal class AuthFlow(private val app: AppModel) {
    enum class Step(val title: String, val label: String) {
        START("", ""),
        PASSWORD("Enter your password", "Password"),
        RESET_CODE("Check your messages", "Verification code"),
        RESET_PASSWORD("Choose a new password", "New password"),
        MFA("Verify your sign-in", "Verification code"),
        SIGNUP_PASSWORD("Create a password", "Password"),
        SIGNUP_EMAIL("Add your email", "Email"),
        SIGNUP_USERNAME("Choose a username", "Username"),
        SIGNUP_PHONE("Add your phone number", "Phone number"),
        SIGNUP_FIRST_NAME("Enter your first name", "First name"),
        SIGNUP_LAST_NAME("Enter your last name", "Last name"),
        SIGNUP_LEGAL("Accept the terms", ""),
        VERIFY_EMAIL("Check your email", "Verification code"),
        VERIFY_PHONE("Check your messages", "Verification code"),
    }

    var step by mutableStateOf(Step.START)
        private set
    var identifier by mutableStateOf("")
    var error by mutableStateOf<String?>(null)
        private set
    var working by mutableStateOf(false)
        private set
    private var signIn: SignIn? = null
    private var signUp: SignUp? = null
    private var mfa = MfaType.TOTP

    val identifierLabel: String?
        get() {
            val factors = Clerk.enabledFirstFactorAttributes
            val email = "email_address" in factors
            val username = "username" in factors
            return when {
                email && username -> "Email or username"
                email -> "Email"
                username -> "Username"
                else -> null
            }
        }
    val googleEnabled: Boolean
        get() = Clerk.socialProviders[OAuthProvider.GOOGLE.strategy]?.let { it.enabled && it.authenticatable } == true
    val canReset: Boolean
        get() = signIn?.supportedFirstFactors.orEmpty().any { it.strategy in resetStrategies }

    fun startOver() {
        step = Step.START
        error = null
        signIn = null
        signUp = null
    }

    suspend fun run(block: suspend () -> Unit) {
        if (working) return
        working = true
        error = null
        try {
            block()
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            error = e.message ?: "Something went wrong."
        } finally {
            working = false
        }
    }

    suspend fun start() {
        val value = identifier.trim()
        try {
            route(Clerk.auth.signIn { identifier = value }.requireValue())
        } catch (e: ClerkFailure) {
            if (e.code !in setOf("form_identifier_not_found", "invitation_account_not_exists")) throw e
            route(Clerk.auth.signUp {
                if ('@' in value) email = value else username = value
            }.requireValue())
        }
    }

    suspend fun google() {
        val result = if (Clerk.isGoogleOneTapEnabled) {
            Clerk.auth.signInWithGoogleOneTap()
        } else {
            Clerk.auth.signInWithOAuth(OAuthProvider.GOOGLE)
        }
        when (val outcome = result.requireValue().outcome) {
            is OAuthResult.Outcome.SignIn -> route(outcome.signIn)
            is OAuthResult.Outcome.SignUp -> route(outcome.signUp)
            OAuthResult.Outcome.Empty -> throw IllegalStateException("Couldn't sign in. Try again.")
        }
    }

    suspend fun signInKid(code: String) {
        val ticket = app.api.post<KidLoginTicket>("/auth/kid-login", false, "code" to code)
        route(Clerk.auth.signInWithTicket(ticket.ticket).requireValue())
    }

    suspend fun signUpKid(token: String, name: String, handle: String) {
        val ticket = app.api.post<KidLoginTicket>("/auth/kid-signup", false,
            "token" to token, "display_name" to name.trim(), "handle" to handle)
        app.clearInvite()
        app.showJoin = false
        ticket.familyId?.let(app::preferFamily)
        route(Clerk.auth.signInWithTicket(ticket.ticket).requireValue())
    }

    suspend fun submit(value: String) {
        when (step) {
            Step.START -> start()
            Step.PASSWORD -> route(requireNotNull(signIn).verifyWithPassword(value).requireValue())
            Step.RESET_CODE -> route(requireNotNull(signIn).verifyCode(value.trim()).requireValue())
            Step.RESET_PASSWORD -> route(requireNotNull(signIn).resetPassword(value, true).requireValue())
            Step.MFA -> route(requireNotNull(signIn).verifyMfaCode(value.trim(), mfa).requireValue())
            Step.VERIFY_EMAIL -> route(requireNotNull(signUp).verifyCode(value.trim(), VerificationType.EMAIL).requireValue())
            Step.VERIFY_PHONE -> route(requireNotNull(signUp).verifyCode(value.trim(), VerificationType.PHONE).requireValue())
            else -> {
                val requirement = step
                route(requireNotNull(signUp).update {
                    when (requirement) {
                        Step.SIGNUP_PASSWORD -> password = value
                        Step.SIGNUP_EMAIL -> email = value.trim()
                        Step.SIGNUP_USERNAME -> username = value.trim()
                        Step.SIGNUP_PHONE -> phone = value.trim()
                        Step.SIGNUP_FIRST_NAME -> firstName = value.trim()
                        Step.SIGNUP_LAST_NAME -> lastName = value.trim()
                        Step.SIGNUP_LEGAL -> legalAccepted = true
                        else -> error("Invalid sign-up step")
                    }
                }.requireValue())
            }
        }
    }

    suspend fun resetPassword() {
        val attempt = requireNotNull(signIn)
        signIn = if (attempt.supportedFirstFactors.orEmpty().any { it.strategy == "reset_password_email_code" }) {
            attempt.sendResetPasswordEmailCode().requireValue()
        } else {
            attempt.sendResetPasswordPhoneCode().requireValue()
        }
        step = Step.RESET_CODE
    }

    suspend fun resendVerification() {
        signUp = when (step) {
            Step.VERIFY_EMAIL -> requireNotNull(signUp).sendEmailCode().requireValue()
            Step.VERIFY_PHONE -> requireNotNull(signUp).sendPhoneCode().requireValue()
            else -> return
        }
    }

    private suspend fun route(attempt: SignIn) {
        signIn = attempt
        when (attempt.status) {
            SignIn.Status.COMPLETE -> activate(attempt.createdSessionId)
            SignIn.Status.NEEDS_FIRST_FACTOR -> {
                if (attempt.supportedFirstFactors.orEmpty().any { it.strategy == "password" }) {
                    step = Step.PASSWORD
                } else {
                    throw IllegalStateException("Use a password-enabled account or continue with Google.")
                }
            }
            SignIn.Status.NEEDS_NEW_PASSWORD -> step = Step.RESET_PASSWORD
            SignIn.Status.NEEDS_SECOND_FACTOR, SignIn.Status.NEEDS_CLIENT_TRUST -> {
                val factors = attempt.supportedSecondFactors.orEmpty().map { it.strategy }
                mfa = when {
                    "totp" in factors -> MfaType.TOTP
                    "email_code" in factors -> {
                        signIn = attempt.sendMfaEmailCode().requireValue()
                        MfaType.EMAIL_CODE
                    }
                    "phone_code" in factors -> {
                        signIn = attempt.sendMfaPhoneCode().requireValue()
                        MfaType.PHONE_CODE
                    }
                    "backup_code" in factors -> MfaType.BACKUP_CODE
                    else -> throw IllegalStateException("This account needs an unsupported verification method.")
                }
                step = Step.MFA
            }
            else -> throw IllegalStateException("Couldn't sign in. Try again.")
        }
    }

    private suspend fun route(attempt: SignUp) {
        signUp = attempt
        if (attempt.status == SignUp.Status.COMPLETE) {
            activate(attempt.createdSessionId)
            return
        }
        val missing = attempt.missingFields
        val unverified = attempt.unverifiedFields
        step = when {
            "email_address" in missing -> Step.SIGNUP_EMAIL
            "username" in missing -> Step.SIGNUP_USERNAME
            "phone_number" in missing -> Step.SIGNUP_PHONE
            "password" in missing -> Step.SIGNUP_PASSWORD
            "first_name" in missing -> Step.SIGNUP_FIRST_NAME
            "last_name" in missing -> Step.SIGNUP_LAST_NAME
            "legal_accepted" in missing -> Step.SIGNUP_LEGAL
            "email_address" in unverified -> {
                signUp = attempt.sendEmailCode().requireValue()
                Step.VERIFY_EMAIL
            }
            "phone_number" in unverified -> {
                signUp = attempt.sendPhoneCode().requireValue()
                Step.VERIFY_PHONE
            }
            else -> throw IllegalStateException("Couldn't finish creating your account. Try again.")
        }
    }

    private suspend fun activate(sessionId: String?) {
        if (Clerk.session?.id == sessionId && sessionId != null) return
        Clerk.auth.setActive(sessionId ?: error("Clerk didn't return a session.")).requireValue()
    }

    private companion object {
        val resetStrategies = setOf("reset_password_email_code", "reset_password_phone_code")
    }
}
