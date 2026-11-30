package com.orailnoor.privateagent

import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.service.voice.VoiceInteractionService
import android.service.voice.VoiceInteractionSession
import android.service.voice.VoiceInteractionSessionService

/**
 * Phase 5 item 8 — default-assistant voice interaction.
 *
 * Correct split (Android Assist API):
 * - [RakibVoiceInteractionService] : VoiceInteractionService — the
 *   entry point the user picks as the default assistant. It holds no
 *   session logic itself.
 * - [RakibVoiceInteractionSessionService] : VoiceInteractionSessionService
 *   — this is the class that owns `onNewSession` and creates sessions.
 * - [RakibVoiceInteractionSession] : VoiceInteractionSession — when the
 *   user long-presses home, `onShow` launches the app with the
 *   `assistant_launch` flag, so Dart auto-connects Live and turns
 *   voice on (Home checks `consumeAssistantLaunch` on startup).
 *
 * Honest limits: Android only lets the USER choose the default
 * assistant in system Settings — the app can never set itself. If the
 * service is not chosen, nothing here runs; Settings shows the real
 * RoleManager status.
 */
class RakibVoiceInteractionService : VoiceInteractionService() {

    override fun onReady() {
        super.onReady()
    }
}

class RakibVoiceInteractionSessionService : VoiceInteractionSessionService() {

    override fun onNewSession(args: Bundle?): VoiceInteractionSession {
        return RakibVoiceInteractionSession(this)
    }
}

class RakibVoiceInteractionSession(context: Context) :
    VoiceInteractionSession(context) {

    override fun onShow(args: Bundle?, showFlags: Int) {
        super.onShow(args, showFlags)
        // Open the app minimised: launch MainActivity with the
        // assistant flag, then hide the session UI. The activity
        // backgrounds itself to the bubble when Live starts.
        val intent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            putExtra("assistant_launch", true)
        }
        context.startActivity(intent)
        hide()
    }
}
