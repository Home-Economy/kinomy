package com.jiayangchen.kinomy

import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.callbackFlow
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener

class Realtime(private val api: ApiClient) {
    @Volatile private var socket: WebSocket? = null

    fun events() = callbackFlow {
        val ws = api.http.newWebSocket(api.realtimeRequest(), object : WebSocketListener() {
            override fun onMessage(webSocket: WebSocket, text: String) {
                runCatching { wireJson.decodeFromString<RealtimeEvent>(text) }.getOrNull()?.let { trySend(it) }
            }

            override fun onClosing(webSocket: WebSocket, code: Int, reason: String) {
                webSocket.close(code, null)
            }

            override fun onClosed(webSocket: WebSocket, code: Int, reason: String) {
                close()
            }

            override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
                response?.close()
                close(t)
            }
        })
        socket = ws
        awaitClose {
            if (socket === ws) socket = null
            ws.cancel()
        }
    }

    fun refreshMemberships() {
        socket?.send("refresh")
    }
}
