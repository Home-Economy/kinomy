package com.jiayangchen.kinomy

import android.os.Handler
import android.os.Looper
import androidx.compose.runtime.mutableStateMapOf
import kotlinx.coroutines.channels.awaitClose
import kotlinx.coroutines.flow.callbackFlow
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener

class Realtime(private val api: ApiClient) {
    @Volatile private var socket: WebSocket? = null
    private val main = Handler(Looper.getMainLooper())

    /** Latest live price per symbol, for screens that subscribed to it. */
    val prices = mutableStateMapOf<String, LiveQuote>()

    /** How many screens want each (family, symbol). Restored on every reconnect. */
    private val wanted = HashMap<Pair<String, String>, Int>()

    fun events() = callbackFlow {
        val ws = api.http.newWebSocket(api.realtimeRequest(), object : WebSocketListener() {
            override fun onOpen(webSocket: WebSocket, response: Response) {
                resubscribeAll(webSocket)
            }

            override fun onMessage(webSocket: WebSocket, text: String) {
                val obj = runCatching { wireJson.parseToJsonElement(text).jsonObject }.getOrNull() ?: return
                if (obj["type"]?.jsonPrimitive?.contentOrNull == "price") {
                    receivePrice(obj)
                    return
                }
                runCatching { wireJson.decodeFromJsonElement(RealtimeEvent.serializer(), obj) }.getOrNull()?.let { trySend(it) }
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

    fun subscribe(familyId: String, symbols: List<String>) {
        val added = synchronized(wanted) {
            symbols.distinct().filter { symbol ->
                val key = familyId to symbol
                val count = wanted[key] ?: 0
                wanted[key] = count + 1
                count == 0
            }
        }
        if (added.isNotEmpty()) socket?.send(message("subscribe", familyId, added))
    }

    fun unsubscribe(familyId: String, symbols: List<String>) {
        val removed = synchronized(wanted) {
            symbols.distinct().filter { symbol ->
                val key = familyId to symbol
                val count = (wanted[key] ?: 0) - 1
                if (count <= 0) wanted.remove(key) else wanted[key] = count
                count <= 0
            }
        }
        if (removed.isEmpty()) return
        socket?.send(message("unsubscribe", familyId, removed))
        main.post {
            val stillWanted = synchronized(wanted) { wanted.keys.map { it.second }.toSet() }
            removed.filter { it !in stillWanted }.forEach { prices.remove(it) }
        }
    }

    fun clear() {
        synchronized(wanted) { wanted.clear() }
        main.post { prices.clear() }
    }

    private fun resubscribeAll(ws: WebSocket) {
        val byFamily = synchronized(wanted) { wanted.keys.groupBy({ it.first }, { it.second }) }
        byFamily.forEach { (familyId, symbols) -> ws.send(message("subscribe", familyId, symbols)) }
    }

    private fun receivePrice(obj: JsonObject) {
        val symbol = obj["symbol"]?.jsonPrimitive?.contentOrNull ?: return
        val price = obj["price"]?.jsonPrimitive?.contentOrNull?.toBigDecimalOrNull() ?: return
        val prev = obj["prev_close"]?.jsonPrimitive?.contentOrNull?.toBigDecimalOrNull()
        main.post { prices[symbol] = LiveQuote(price, prev) }
    }

    private fun message(type: String, familyId: String, symbols: List<String>) = JsonObject(mapOf(
        "type" to JsonPrimitive(type),
        "family_id" to JsonPrimitive(familyId),
        "symbols" to JsonArray(symbols.take(50).map { JsonPrimitive(it) }),
    )).toString()
}
