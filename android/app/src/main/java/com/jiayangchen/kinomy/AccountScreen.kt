package com.jiayangchen.kinomy

import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.text.input.KeyboardType
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.clerk.api.Clerk
import com.clerk.api.user.User
import com.clerk.api.user.updatePassword

@Composable
fun AccountScreen(app: AppModel) {
    val user by Clerk.userFlow.collectAsStateWithLifecycle()
    val account = user
    val action = remember { FeatureAction() }
    var currentPassword by remember { mutableStateOf("") }
    var newPassword by remember { mutableStateOf("") }
    var changed by remember { mutableStateOf(false) }

    FeaturePage("Account", back = { if (!action.busy) app.showAccount = false }, action = action) {
        if (account == null) {
            LoadingScreen()
        } else {
            Panel {
                if (app.isParent) {
                    account.primaryEmailAddress?.let { FeatureRow("Email", it.emailAddress) }
                    account.username?.let { FeatureRow("Username", it) }
                }
                if (!account.passwordEnabled && !app.isParent) FeatureRow("Sign-in", "Parent's QR code")
                if (!account.passwordEnabled && app.isParent) {
                    val providers = account.externalAccounts.orEmpty()
                    FeatureRow("Sign-in", if (providers.isEmpty()) "Clerk" else "Connected account")
                }
                if (account.passwordEnabled && !app.isParent) FeatureRow("Sign-in", "Password or parent's QR code")
            }
            if (account.passwordEnabled) {
                val passwordKeyboard = KeyboardOptions(keyboardType = KeyboardType.Password)
                SectionLabel("Change password")
                Field(currentPassword, { currentPassword = it; changed = false }, "Current password",
                    keyboardOptions = passwordKeyboard, password = true)
                Field(newPassword, { newPassword = it; changed = false }, "New password",
                    keyboardOptions = passwordKeyboard, password = true)
                FeatureButton("Update password", action, currentPassword.isNotBlank() && newPassword.length >= 8) {
                    account.updatePassword(User.UpdatePasswordParams(
                        currentPassword = currentPassword,
                        newPassword = newPassword,
                    )).requireValue()
                    currentPassword = ""
                    newPassword = ""
                    changed = true
                }
                if (changed) Text("Password updated", color = Cobalt.Gain)
            }
        }
    }
}
