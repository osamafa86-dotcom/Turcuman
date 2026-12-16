package org.emdatra.tercuman.net

import java.util.concurrent.Executor
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString
import okio.ByteString.Companion.toByteString
import org.emdatra.tercuman.core.Transport

/**
 * The client for engine connections. `SessionClient` has no timer of its own, so a connection that never opens
 * or goes silent must end here: [CONNECT_TIMEOUT_S] for the upgrade, a ping every [PING_INTERVAL_S] (a missing
 * pong fails the socket). No read timeout: the socket may be quiet for as long as nobody speaks.
 */
fun engineHttpClient(): OkHttpClient = OkHttpClient.Builder()
    .connectTimeout(CONNECT_TIMEOUT_S, TimeUnit.SECONDS)
    .readTimeout(0, TimeUnit.SECONDS)
    .pingInterval(PING_INTERVAL_S, TimeUnit.SECONDS)
    .build()

private const val CONNECT_TIMEOUT_S = 10L
private const val PING_INTERVAL_S = 20L

/** The engine's address (`wss://host/v1/session`, `ws://…`) as OkHttp reads it, or null if blank or unparsable. */
fun engineUrl(url: String): HttpUrl? {
    val trimmed = url.trim()
    val http = when {
        trimmed.startsWith("wss://", ignoreCase = true) -> "https://" + trimmed.substring(6)
        trimmed.startsWith("ws://", ignoreCase = true) -> "http://" + trimmed.substring(5)
        else -> trimmed // http(s) works for a WebSocket too; anything else does not parse
    }
    return http.toHttpUrlOrNull()
}

/** The status a missing or unusable engine address reports: the client treats it as ended and does not retry. */
private const val NO_ADDRESS_STATUS = 404

/**
 * One WebSocket to the engine (spec §3): [url] as given, `Authorization: Bearer <token>` and
 * `X-Install-Id: <installId>`. One instance is one connection.
 *
 * Every listener call goes through [callbacks], in order (the main thread in the app). A close frame from the
 * server is answered here and reported once; a refused upgrade reports its HTTP status, a network failure null.
 */
class OkHttpTransport(
    private val client: OkHttpClient,
    private val url: String,
    private val token: String,
    private val installId: String,
    private val callbacks: Executor,
) : Transport {
    private var socket: WebSocket? = null

    /** Set by the first close or failure: only one of them is reported. */
    private val finished = AtomicBoolean(false)

    override fun open(listener: Transport.Listener) {
        val address = engineUrl(url)
        if (address == null) {
            finish { listener.onFailure(NO_ADDRESS_STATUS) }
            return
        }
        val request = Request.Builder()
            .url(address)
            .header("Authorization", "Bearer $token")
            .header("X-Install-Id", installId)
            .build()
        socket = client.newWebSocket(request, object : WebSocketListener() {
            override fun onOpen(webSocket: WebSocket, response: Response) {
                callbacks.execute { listener.onOpen() }
            }

            override fun onMessage(webSocket: WebSocket, text: String) {
                callbacks.execute { listener.onText(text) }
            }

            override fun onMessage(webSocket: WebSocket, bytes: ByteString) {
                val copy = bytes.toByteArray()
                callbacks.execute { listener.onBinary(copy) }
            }

            override fun onClosing(webSocket: WebSocket, code: Int, reason: String) {
                webSocket.close(code, null) // finish the close handshake: the client never does after a server close
                finish { listener.onClosed(code) }
            }

            override fun onClosed(webSocket: WebSocket, code: Int, reason: String) {
                finish { listener.onClosed(code) }
            }

            override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
                val status = response?.code
                finish { listener.onFailure(status) }
            }
        })
    }

    override fun sendText(text: String): Boolean = socket?.send(text) ?: false

    override fun sendBinary(bytes: ByteArray): Boolean = socket?.send(bytes.toByteString()) ?: false

    override fun close() {
        socket?.close(NORMAL_CLOSURE, null)
    }

    private fun finish(report: () -> Unit) {
        if (finished.compareAndSet(false, true)) callbacks.execute(report)
    }

    private companion object {
        const val NORMAL_CLOSURE = 1000
    }
}
