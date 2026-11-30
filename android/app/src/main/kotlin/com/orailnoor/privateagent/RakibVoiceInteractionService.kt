package com.orailnoor.privateagent

import android.content.Intent
import android.os.Bundle
import android.service.voice.VoiceInteractionService
import android.service.voice.VoiceInteractionSession

/**
 * Phase 5 item 8 — default-assistant voice interaction service.
 *
 * When the user picks Rakib Assistant as the system default assistant
 * (Settings > Default Assistant > Choose default assistant), Android
 * binds this service, and long-pressing home opens [Session]. The
 * session immediately launches the app minimised with the
 * `assistant_launch` flag, so Dart auto-connects Live and turns voice
 * on (Home checks `consumeAssistantLaunch` on startup).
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

    override fun onNewSession(args: Bundle?): VoiceInteractionSession {
        return Session(this)
    }

    class Session(service: VoiceInteractionService) : VoiceInteractionSession(service) {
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
}
