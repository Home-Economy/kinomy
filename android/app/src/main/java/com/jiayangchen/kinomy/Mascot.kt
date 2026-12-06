package com.jiayangchen.kinomy

import androidx.annotation.DrawableRes
import androidx.compose.foundation.Image
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.unit.dp

/**
 * Bo the bull's poses. Art is in res/drawable-nodpi as bo_<pose>, built from
 * assets/bo by scripts/bo-assets.mjs. Brand moments only: never on
 * money-critical screens. Peeking (Bo's head) is wider than tall.
 */
enum class BoPose(@DrawableRes val res: Int) {
    Waving(R.drawable.bo_waving),
    Cheer(R.drawable.bo_cheer),
    Celebrating(R.drawable.bo_celebrating),
    Thinking(R.drawable.bo_thinking),
    Sleeping(R.drawable.bo_sleeping),
    Worried(R.drawable.bo_worried),
    Shrug(R.drawable.bo_shrug),
    Saving(R.drawable.bo_saving),
    Tossing(R.drawable.bo_tossing),
    Card(R.drawable.bo_card),
    Chores(R.drawable.bo_chores),
    Peeking(R.drawable.bo_peeking),
}

/** Bo, centered across the full width. */
@Composable
fun Bo(size: Int = 128, pose: BoPose = BoPose.Waving) {
    Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
        Image(painterResource(pose.res), "Bo the bull", Modifier.size(size.dp))
    }
}
