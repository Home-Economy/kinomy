package com.jiayangchen.kinomy

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.util.LruCache
import com.clerk.api.Clerk
import com.clerk.api.network.serialization.ClerkResult
import java.io.File
import java.io.IOException
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNamingStrategy
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import okhttp3.Cache
import okhttp3.Call
import okhttp3.Callback
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.MultipartBody
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException

@OptIn(ExperimentalSerializationApi::class)
val wireJson = Json {
    namingStrategy = JsonNamingStrategy.SnakeCase
    ignoreUnknownKeys = true
}

class ApiClient(cacheDir: File? = null) {
    private val base = BuildConfig.API_BASE_URL.toHttpUrl()
    private val jsonMediaType = "application/json".toMediaType()
    private val tokenMutex = Mutex()
    private var inFlightToken: CompletableDeferred<String>? = null

    internal val http = OkHttpClient.Builder()
        .callTimeout(20, TimeUnit.SECONDS)
        .pingInterval(25, TimeUnit.SECONDS)
        .followRedirects(false)
        .apply {
            if (cacheDir != null) {
                cache(Cache(File(cacheDir, "http_cache"), 50L * 1024 * 1024))
            }
        }
        .build()

    suspend inline fun <reified T> call(fn: String, vararg args: Pair<String, Any?>): T =
        post("/api/rpc/$fn", true, *args)

    suspend fun callRaw(fn: String, vararg args: Pair<String, Any?>): ByteArray =
        requestJson("/api/rpc/$fn", "POST", true, args)

    suspend inline fun <reified T> decodeOffMain(bytes: ByteArray): T = withContext(Dispatchers.Default) {
        wireJson.decodeFromString(bytes.decodeToString())
    }

    suspend fun run(fn: String, vararg args: Pair<String, Any?>) {
        callRaw(fn, *args)
    }

    suspend inline fun <reified T> post(
        path: String,
        authenticated: Boolean = true,
        vararg args: Pair<String, Any?>,
    ): T {
        val bytes = requestJson(path, "POST", authenticated, args)
        return decodeOffMain(bytes)
    }

    suspend fun requestJson(
        path: String,
        method: String,
        authenticated: Boolean,
        args: Array<out Pair<String, Any?>>,
    ): ByteArray {
        val body = withContext(Dispatchers.Default) {
            val data = JsonObject(args.associate { (key, value) -> key to value.asJson() })
            data.toString().toRequestBody(jsonMediaType)
        }
        return request(path, method, body, authenticated)
    }

    suspend fun removeKid(familyId: String, kidId: String, pin: String, idempotencyKey: String) {
        requestJson("/api/families/$familyId/kids/$kidId", "DELETE", true,
            arrayOf("pin" to pin, "idempotency_key" to idempotencyKey))
    }

    suspend fun uploadPhoto(familyId: String, occurrenceId: String, bytes: ByteArray, mime: String): String {
        val body = MultipartBody.Builder().setType(MultipartBody.FORM)
            .addFormDataPart("photo", "chore", bytes.toRequestBody(mime.toMediaType()))
            .build()
        val data = request(photoPath(familyId, occurrenceId), "POST", body)
        return decodeOffMain<PhotoUploaded>(data).photoPath
    }

    suspend fun photo(familyId: String, occurrenceId: String): ByteArray =
        request(photoPath(familyId, occurrenceId), "GET")

    private fun photoPath(familyId: String, occurrenceId: String) =
        "/api/families/$familyId/chore-occurrences/$occurrenceId/photo"

    suspend fun uploadItemPhoto(familyId: String, jpeg: ByteArray): String {
        val body = MultipartBody.Builder().setType(MultipartBody.FORM)
            .addFormDataPart("photo", "item", jpeg.toRequestBody("image/jpeg".toMediaType()))
            .build()
        val data = request("/api/families/$familyId/store-items/photo", "POST", body)
        return decodeOffMain<PhotoUploaded>(data).photoPath
    }

    suspend fun itemPhoto(familyId: String, itemId: String): ByteArray =
        request("/api/families/$familyId/store-items/$itemId/photo", "GET")

    /** Chart bars, oldest first (GET /api/market/bars). */
    suspend fun marketBars(familyId: String, symbol: String, range: String): List<BarsResponse.Bar> {
        val bytes = request("/api/market/bars", "GET",
            query = listOf("family_id" to familyId, "symbol" to symbol, "range" to range))
        return decodeOffMain<BarsResponse>(bytes).bars
    }

    /** Day, 52-week and all-time stats for one symbol (GET /api/market/stats). */
    suspend fun marketStats(familyId: String, symbol: String): MarketStats {
        val bytes = request("/api/market/stats", "GET", query = listOf("family_id" to familyId, "symbol" to symbol))
        return decodeOffMain<MarketStatsResponse>(bytes).stats
    }

    internal suspend fun realtimeRequest(): Request =
        authorized("/realtime", true).build()

    private suspend fun bearerToken(): String {
        var existing: CompletableDeferred<String>? = null
        var created: CompletableDeferred<String>? = null
        tokenMutex.withLock {
            existing = inFlightToken
            if (existing == null) {
                created = CompletableDeferred()
                inFlightToken = created
            }
        }
        existing?.let { return it.await() }
        val deferred = created!!
        return try {
            val token = (Clerk.auth.getToken() as? ClerkResult.Success)?.value
                ?: throw ApiError(401, "not_authenticated")
            deferred.complete(token)
            token
        } catch (e: Throwable) {
            deferred.completeExceptionally(e)
            throw e
        } finally {
            tokenMutex.withLock {
                if (inFlightToken === deferred) inFlightToken = null
            }
        }
    }

    private suspend fun authorized(
        path: String,
        authenticated: Boolean,
        query: List<Pair<String, String>> = emptyList(),
    ): Request.Builder {
        val url = base.newBuilder().encodedPath(path)
            .apply { query.forEach { (k, v) -> addQueryParameter(k, v) } }
            .build()
        return Request.Builder().url(url).apply {
            if (authenticated) {
                header("Authorization", "Bearer ${bearerToken()}")
            }
        }
    }

    private suspend fun request(
        path: String,
        method: String,
        body: RequestBody? = null,
        authenticated: Boolean = true,
        query: List<Pair<String, String>> = emptyList(),
    ): ByteArray {
        val request = authorized(path, authenticated, query).method(method, body).build()
        val (status, bytes) = try {
            http.newCall(request).await()
        } catch (e: CancellationException) {
            throw e
        } catch (_: IOException) {
            throw ApiError(0, "network")
        }
        // Server always maps { ok: false } to a non-2xx HTTP status, so skip
        // decoding ErrorBody on 2xx responses (and never UTF-8 decode binary photos!).
        if (status !in 200..299) {
            val error = withContext(Dispatchers.Default) {
                runCatching { wireJson.decodeFromString<ErrorBody>(bytes.decodeToString()) }.getOrNull()
            }
            throw ApiError(status, error?.error ?: "server_error", error?.detail, error?.attemptsLeft,
                error?.lockedUntil)
        }
        return bytes
    }

    private fun Any?.asJson(): JsonElement = when (this) {
        null -> JsonNull
        is String -> JsonPrimitive(this)
        is Boolean -> JsonPrimitive(this)
        is Int -> JsonPrimitive(this)
        is Long -> JsonPrimitive(this)
        is Iterable<*> -> JsonArray(map { it.asJson() })
        is JsonElement -> this
        else -> error("Unsupported RPC argument type")
    }
}

private suspend fun Call.await(): Pair<Int, ByteArray> = suspendCancellableCoroutine { continuation ->
    continuation.invokeOnCancellation { cancel() }
    enqueue(object : Callback {
        override fun onFailure(call: Call, e: IOException) {
            continuation.resumeWithException(e)
        }

        override fun onResponse(call: Call, response: Response) {
            response.use {
                try {
                    continuation.resume(it.code to (it.body?.bytes() ?: byteArrayOf()))
                } catch (e: IOException) {
                    continuation.resumeWithException(e)
                }
            }
        }
    })
}

@Serializable
private data class ErrorBody(
    val ok: Boolean? = null,
    val error: String? = null,
    val detail: String? = null,
    val attemptsLeft: Int? = null,
    val lockedUntil: String? = null,
)

class ApiError(
    val status: Int,
    val code: String,
    val detail: String? = null,
    val attemptsLeft: Int? = null,
    val lockedUntil: String? = null,
) : Exception() {
    override val message: String
        get() = when (code) {
            "insufficient_funds" -> "Not enough money for that."
            "daily_limit_exceeded" -> "That's over your daily sending limit" + (detail?.let { " ($it)." } ?: ".")
            "wallet_frozen" -> "Your wallet is frozen. Ask a parent."
            "wrong_pin" -> attemptsLeft?.let { "Wrong PIN. $it ${if (it == 1) "try" else "tries"} left." } ?: "Wrong PIN."
            "pin_locked" -> "Too many wrong PINs. Try again in 15 minutes."
            "pin_not_set" -> "Set a PIN first."
            "handle_taken" -> "That handle is taken in this family."
            "invalid_handle" -> "Handles are 3–20 letters, numbers or underscores."
            "invite_expired" -> "That code expired. Ask for a new one."
            "invite_used" -> "That code was already used."
            "invite_invalid" -> "That code isn't valid."
            "already_member" -> "You're already in this family."
            "already_claimed" -> "Someone already claimed that chore."
            "not_a_member" -> "You're not in this family."
            "parent_only" -> "Only parents can do that."
            "request_not_pending" -> "That request was already handled."
            "invalid_amount" -> "Enter an amount."
            "memo_too_long" -> "Notes can be up to 140 characters."
            "cannot_pay_self" -> "You can't pay yourself."
            "invalid_recipient" -> "Parents share the family bank, so they can't pay each other."
            "password_rejected" -> detail ?: "Clerk rejected that password."
            "not_authenticated" -> "Please sign in again."
            "rate_limited" -> "Slow down a little and try again."
            "network" -> "Can't reach kinomy. Check your connection."
            "login_code_invalid" -> "That sign-in code isn't valid. Ask a parent for a new one."
            "login_code_used" -> "That sign-in code was already used. Ask a parent for a new one."
            "login_code_expired" -> "That sign-in code expired. Ask a parent for a new one."
            "login_create_failed" -> "Couldn't create your account. Try again in a moment."
            "parent_invite" -> "That code is for a parent. Create your account first, then you'll join."
            "invalid_name" -> "Enter your name (up to 40 characters)."
            "login_failed" -> "Couldn't sign in. Try again."
            "not_kid" -> "Only kids can buy from the store."
            "item_not_found" -> "That item isn't in the store anymore."
            "out_of_stock" -> "Sold out" + (detail?.let { " ($it)." } ?: ".")
            "price_changed" -> "The price just changed. Take another look."
            "code_invalid" -> "That pay code expired. Ask for a new one."
            "code_used" -> "That pay code was already used."
            "card_not_found" -> "This card isn't set up."
            "card_frozen" -> "This card is frozen."
            "card_in_use" -> "That card is already set up."
            "over_card_limit" -> detail ?: "That's over this card's limit."
            "request_closed" -> "This request is closed."
            "request_expired" -> "This request expired."
            "sale_not_found" -> "Couldn't find that sale."
            "sale_not_pending" -> "That order was already handled."
            "sale_not_paid" -> "That sale wasn't paid."
            "already_refunded" -> "Already refunded."
            "kids_only" -> "Only kids can do that."
            "unsupported_image" -> "Use a JPEG, PNG or WebP photo."
            "trading_disabled" -> "Trading is turned off for you."
            "stocks_disabled" -> "Stocks aren't available in this family yet."
            "shorting_disabled" -> "Shorting is turned off for you."
            "over_investing_cap" -> "That's over your investing limit."
            "below_minimum" -> "The minimum is $1."
            "whole_shares_only" -> "Shorts are whole shares only."
            "insufficient_position" -> "You don't have that many shares."
            "has_long_position" -> "Sell your shares before shorting."
            "has_short_position" -> "Cover your short before buying."
            "crypto_long_only" -> "Crypto can't be shorted."
            "not_tradable" -> "This can't be traded right now."
            "not_fractionable" -> "This one trades in whole shares."
            "order_not_open" -> "That order is already closed."
            "order_not_found" -> "Couldn't find that order."
            "invalid_order" -> "Check the order details."
            "instrument_not_found" -> "Couldn't find that stock or coin."
            "kid_only" -> "Only kids can trade."
            "invalid_exit" -> "Auto-sell has to be above the price and the loss limit below it (the other way round for a short)."
            "order_not_modifiable" -> "That order can't be changed."
            "unlock_expired" -> "Your trading unlock ran out. Enter your PIN again."
            "market_data_unavailable" -> "Charts aren't available right now."
            else -> detail ?: "Something went wrong."
        }
}

/** Shared in-memory bitmap cache with in-flight deduplication and inSampleSize downsampling. */
internal object PhotoMemoryCache {
    private val cache = object : LruCache<String, Bitmap>(32 * 1024) {
        override fun sizeOf(key: String, value: Bitmap): Int = (value.allocationByteCount / 1024).coerceAtLeast(1)
    }
    private val lock = Mutex()
    private val inFlight = HashMap<String, CompletableDeferred<Bitmap?>>()

    fun get(key: String): Bitmap? = cache.get(key)

    suspend fun load(key: String, maxPx: Int, fetch: suspend () -> ByteArray): Bitmap? {
        cache.get(key)?.let { return it }
        var existing: CompletableDeferred<Bitmap?>? = null
        var created: CompletableDeferred<Bitmap?>? = null
        lock.withLock {
            cache.get(key)?.let { return it }
            existing = inFlight[key]
            if (existing == null) {
                created = CompletableDeferred()
                inFlight[key] = created!!
            }
        }
        existing?.let { return it.await() }
        val deferred = created!!
        return try {
            val bytes = fetch()
            val decoded = withContext(Dispatchers.Default) { decodeSampled(bytes, maxPx) }
            if (decoded != null) cache.put(key, decoded)
            deferred.complete(decoded)
            decoded
        } catch (e: CancellationException) {
            deferred.cancel(e)
            throw e
        } catch (_: Exception) {
            deferred.complete(null)
            null
        } finally {
            lock.withLock {
                if (inFlight[key] === deferred) inFlight.remove(key)
            }
        }
    }

    fun clear() {
        cache.evictAll()
    }

    private fun decodeSampled(bytes: ByteArray, maxPx: Int): Bitmap? {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
        var sample = 1
        val longest = maxOf(bounds.outWidth, bounds.outHeight)
        if (longest > maxPx && maxPx > 0) {
            while (longest / (sample * 2) >= maxPx) sample *= 2
        }
        val opts = BitmapFactory.Options().apply { inSampleSize = sample }
        return BitmapFactory.decodeByteArray(bytes, 0, bytes.size, opts)
    }
}
