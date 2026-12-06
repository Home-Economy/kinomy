package com.jiayangchen.kinomy

import androidx.activity.ComponentActivity
import androidx.activity.compose.LocalActivity
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role as SemanticRole
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch

private data class AddCardTarget(val kidId: String? = null, val capCents: Long = 500)

/** NFC cards: add (tap a card on this phone), limits, freeze, replace, remove. */
@Composable
fun CardsSection(app: AppModel, cards: List<StoreCard>, reload: suspend () -> Unit) {
    val nfc = rememberNfcState()
    val scope = rememberCoroutineScope()
    var adding by remember { mutableStateOf<AddCardTarget?>(null) }
    var editing by remember { mutableStateOf<StoreCard?>(null) }

    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        if (nfc == NfcState.NONE) Text("This phone can't read NFC cards.", color = Cobalt.Muted)
        else Pill("Add a card", { adding = AddCardTarget() }, secondary = true)
        if (cards.isEmpty()) {
            StoreEmpty(pose = BoPose.Card, title = "No cards yet", subtitle =
                "Kids can tap an NFC card or sticker on your phone to pay at the register, no PIN needed. Each tap is capped.")
        } else Panel {
            cards.forEachIndexed { index, card ->
                if (index > 0) HorizontalDivider(color = Cobalt.Divider)
                Row(
                    Modifier.fillMaxWidth().clickable(role = SemanticRole.Button) { editing = card }.padding(vertical = 6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    Box(Modifier.size(40.dp).background(if (card.frozen) Cobalt.Surface2 else Cobalt.Accent.copy(alpha = .18f),
                        CircleShape), contentAlignment = Alignment.Center) {
                        if (card.frozen) Text("❄", color = Cobalt.Muted)
                        else Icon(painterResource(R.drawable.ic_nfc), null, Modifier.size(20.dp), tint = Cobalt.AccentText)
                    }
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        Text("${card.kid.displayName}'s card", style = MaterialTheme.typography.bodyLarge)
                        Text("•••• ${card.uidLast4}${if (card.frozen) " · Frozen" else ""}",
                            style = MaterialTheme.typography.labelMedium, color = Cobalt.Muted)
                    }
                    Text("${money(card.perTapCapCents)} a tap", style = MaterialTheme.typography.labelLarge, color = Cobalt.Muted)
                }
            }
        }
    }

    adding?.let { target ->
        AddCardSheet(app, nfc, target) {
            adding = null
            scope.launch { reload() }
        }
    }
    editing?.let { card ->
        CardEditSheet(app, card, canReplace = nfc != NfcState.NONE,
            close = {
                editing = null
                scope.launch { reload() }
            },
            replace = {
                editing = null
                adding = AddCardTarget(card.kid.membershipId, card.perTapCapCents)
                scope.launch { reload() }
            })
    }
}

/** Pick the kid and the limit, then tap the card. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun AddCardSheet(app: AppModel, nfc: NfcState, target: AddCardTarget, close: () -> Unit) {
    val activity = LocalActivity.current as ComponentActivity
    val scope = rememberCoroutineScope()
    val action = remember { FeatureAction() }
    val kids = app.home?.members.orEmpty().filter { it.role == Role.KID }
    var kidId by remember { mutableStateOf(target.kidId ?: kids.singleOrNull()?.membershipId) }
    var cap by remember { mutableStateOf(centsInput(target.capCents)) }
    var reading by remember { mutableStateOf<Job?>(null) }
    val capCents = decimalCents(cap) ?: 0

    ModalBottomSheet(onDismissRequest = { reading?.cancel(); close() }, sheetState = rememberModalBottomSheetState(true),
        containerColor = Cobalt.Background) {
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 24.dp).padding(bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp)) {
            Display("Add a card", 26)
            if (reading != null) {
                TapCardPane("Hold the card to the back of the phone.") { reading?.cancel() }
            } else {
                Text("Any NFC card or sticker works. A tap pays without a PIN, up to the limit.", color = Cobalt.Muted)
                SectionLabel("Whose card")
                FeaturePicker("Kid", kidId, listOf<Pair<String?, String>>(null to "Choose…") +
                    kids.map { it.membershipId to it.displayName }) { kidId = it }
                FeatureInput(cap, { cap = it }, "Limit per tap", KeyboardType.Decimal)
                ErrorText(action.error)
                if (nfc == NfcState.OFF) NfcOffNotice()
                else Pill("Tap the card", {
                    val kid = kidId ?: return@Pill
                    reading = scope.launch {
                        try {
                            action.run {
                                val uid = readCardUid(activity)
                                app.api.call<CardAdded>("add_store_card", "family_id" to app.familyId, "kid_id" to kid,
                                    "card_uid" to uid, "per_tap_cap_cents" to capCents)
                                close()
                            }
                        } catch (e: CancellationException) {
                            // Canceled: back to the form.
                        } finally {
                            reading = null
                        }
                    }
                }, enabled = kidId != null && capCents > 0 && !action.busy)
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun CardEditSheet(app: AppModel, card: StoreCard, canReplace: Boolean, close: () -> Unit, replace: () -> Unit) {
    val scope = rememberCoroutineScope()
    val action = remember { FeatureAction() }
    var cap by remember { mutableStateOf(centsInput(card.perTapCapCents)) }
    var frozen by remember { mutableStateOf(card.frozen) }
    val capCents = decimalCents(cap) ?: 0

    suspend fun remove() = app.api.run("remove_store_card", "family_id" to app.familyId, "card_id" to card.cardId)

    ModalBottomSheet(onDismissRequest = { if (!action.busy) close() }, sheetState = rememberModalBottomSheetState(true),
        containerColor = Cobalt.Background) {
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 24.dp).padding(bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp)) {
            Display("${card.kid.displayName}'s card", 26)
            Text("•••• ${card.uidLast4}", color = Cobalt.Muted)
            FeatureInput(cap, { cap = it }, "Limit per tap", KeyboardType.Decimal)
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text("Frozen", Modifier.weight(1f), style = MaterialTheme.typography.bodyLarge)
                Switch(frozen, { frozen = it })
            }
            ErrorText(action.error)
            FeatureButton("Save", action, capCents > 0) {
                app.api.run("update_store_card", "family_id" to app.familyId, "card_id" to card.cardId,
                    "per_tap_cap_cents" to capCents, "frozen" to frozen)
                close()
            }
            if (canReplace) FeatureButtonSecondary("Replace card", action) {
                remove()
                replace()
            }
            OutlinedButton(
                onClick = { scope.launch { action.run { remove(); close() } } },
                modifier = Modifier.fillMaxWidth().heightIn(min = 50.dp),
                enabled = !action.busy,
                colors = ButtonDefaults.outlinedButtonColors(contentColor = Cobalt.Loss),
            ) { Text("Remove card") }
        }
    }
}
