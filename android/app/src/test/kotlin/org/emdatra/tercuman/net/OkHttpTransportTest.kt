package org.emdatra.tercuman.net

import java.net.ServerSocket
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import kotlin.test.assertEquals
import kotlin.test.assertNull
import kotlin.test.assertTrue
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import mockwebserver3.SocketEffect
import okhttp3.OkHttpClient
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString
import okio.ByteString.Companion.toByteString
import org.emdatra.tercuman.core.Transport
import org.junit.After
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

/** Runs under Robolectric because OkHttp's Android build is the one on this module's class path. */
@RunWith(RobolectricTestRunner::class)
class OkHttpTransportTest {
    private val server = MockWebServer()
    private val client = engineHttpClient()

    /** What the transport reported, in order: "open", "text …", "binary …", "closed …", "failure …". */
    private val reports = LinkedBlockingQueue<String>()
    private val listener = object : Transport.Listener {
        override fun onOpen() { reports += "open" }
        override fun onText(text: String) { reports += "text $text" }
        override fun onBinary(bytes: ByteArray) { reports += "binary ${bytes.toList()}" }
        override fun onClosed(code: Int) { reports += "closed $code" }
        override fun onFailure(httpStatus: Int?) { reports += "failure $httpStatus" }
    }

    /** What the server's end of the socket received. */
    private val atServer = LinkedBlockingQueue<String>()

    @Before fun setUp() = server.start()

    @After fun tearDown() {
        server.close()
        quick.dispatcher.executorService.shutdown()
        client.dispatcher.executorService.shutdown()
        client.connectionPool.evictAll()
    }

    private fun address() = server.url("/v1/session").toString().replaceFirst("http://", "ws://")

    private fun transport(url: String = address(), http: OkHttpClient = client) =
        OkHttpTransport(http, url, "test-token", "00000000-0000-4000-8000-000000000000", Runnable::run)

    /** A client whose connections must open within [SHORT_OPEN_MS]. */
    private val quick by lazy { engineHttpClient(openTimeoutMillis = SHORT_OPEN_MS) }

    private fun next(): String? = reports.poll(5, TimeUnit.SECONDS)

    private fun upgrade(onOpen: (WebSocket) -> Unit = {}) = MockResponse.Builder().webSocketUpgrade(object : WebSocketListener() {
        override fun onOpen(webSocket: WebSocket, response: Response) = onOpen(webSocket)
        override fun onMessage(webSocket: WebSocket, text: String) { atServer += "text $text" }
        override fun onMessage(webSocket: WebSocket, bytes: ByteString) { atServer += "binary ${bytes.toByteArray().toList()}" }
        override fun onClosing(webSocket: WebSocket, code: Int, reason: String) {
            atServer += "closing $code"
            webSocket.close(code, null)
        }
        override fun onClosed(webSocket: WebSocket, code: Int, reason: String) { atServer += "closed $code" }
    }).build()

    @Test
    fun `transport sends Authorization and X-Install-Id headers and carries text and binary frames each way`() {
        server.enqueue(upgrade { ws ->
            ws.send("""{"type":"ready"}""")
            ws.send(byteArrayOf(1, 2, 3).toByteString())
        })
        val t = transport()
        t.open(listener)
        assertEquals("open", next())
        val request = server.takeRequest()
        assertEquals("/v1/session", request.url.encodedPath)
        assertEquals("Bearer test-token", request.headers["Authorization"])
        assertEquals("00000000-0000-4000-8000-000000000000", request.headers["X-Install-Id"])
        assertEquals("""text {"type":"ready"}""", next())
        assertEquals("binary [1, 2, 3]", next())
        assertTrue(t.sendText("""{"type":"pause"}"""))
        assertTrue(t.sendBinary(byteArrayOf(4, 5)))
        assertEquals("""text {"type":"pause"}""", atServer.poll(5, TimeUnit.SECONDS))
        assertEquals("binary [4, 5]", atServer.poll(5, TimeUnit.SECONDS))
        t.close()
        assertEquals("closing 1000", atServer.poll(5, TimeUnit.SECONDS))
    }

    @Test
    fun `a close from the server is answered and reported once with its code`() {
        server.enqueue(upgrade { ws -> ws.close(4429, null) })
        transport().open(listener)
        assertEquals("open", next())
        assertEquals("closed 4429", next())
        // The server's close completes only when the client answers it (otherwise only after OkHttp's 60 s).
        assertEquals("closing 4429", atServer.poll(5, TimeUnit.SECONDS), "the client's answering close frame")
        assertEquals("closed 4429", atServer.poll(5, TimeUnit.SECONDS), "the close handshake is complete")
        assertNull(reports.poll(1, TimeUnit.SECONDS), "reported once")
    }

    @Test
    fun `a refused upgrade reports its HTTP status`() {
        server.enqueue(MockResponse.Builder().code(401).build())
        server.enqueue(MockResponse.Builder().code(503).build())
        transport().open(listener)
        assertEquals("failure 401", next())
        transport().open(listener)
        assertEquals("failure 503", next())
        assertNull(reports.poll(1, TimeUnit.SECONDS))
    }

    @Test
    fun `a server that is not there is a network failure`() {
        val port = ServerSocket(0).use { it.localPort } // free a moment ago, nobody listens there now
        transport("ws://127.0.0.1:$port/v1/session").open(listener)
        assertEquals("failure null", next())
    }

    @Test
    fun `a blank or unusable address ends the session without a connection`() {
        for (url in listOf("", "   ", "not an address", "ftp://example.invalid/v1/session")) {
            val t = transport(url)
            t.open(listener)
            assertEquals("failure 404", next(), "for '$url'")
            assertEquals(false, t.sendText("x"))
        }
        assertEquals(0, server.requestCount)
    }

    @Test
    fun `the client times out a connection that does not open and pings every 20 seconds, with no read timeout`() {
        assertEquals(10_000, client.connectTimeoutMillis)
        assertEquals(15_000, client.callTimeoutMillis)
        assertEquals(20_000, client.pingIntervalMillis)
        assertEquals(0, client.readTimeoutMillis)
    }

    @Test
    fun `an upgrade that gets no answer fails within the open timeout, once`() {
        server.enqueue(MockResponse.Builder().onResponseStart(SocketEffect.Stall).build())
        val started = System.nanoTime()
        transport(http = quick).open(listener)
        assertEquals("failure null", next())
        val ms = (System.nanoTime() - started) / 1_000_000
        assertTrue(ms in SHORT_OPEN_MS..(SHORT_OPEN_MS + 4_000), "failed after $ms ms")
        assertNull(reports.poll(1, TimeUnit.SECONDS), "reported once")
    }

    @Test
    fun `an open connection that stays quiet for longer than the open timeout is not closed by it`() {
        lateinit var serverSide: WebSocket
        server.enqueue(upgrade { ws -> serverSide = ws })
        val t = transport(http = quick)
        t.open(listener)
        assertEquals("open", next())
        assertNull(reports.poll(3 * SHORT_OPEN_MS, TimeUnit.MILLISECONDS), "nothing happens while it is quiet")
        serverSide.send("""{"type":"state","phase":"idle"}""")
        assertEquals("""text {"type":"state","phase":"idle"}""", next())
        assertTrue(t.sendText("""{"type":"pause"}"""))
        assertEquals("""text {"type":"pause"}""", atServer.poll(5, TimeUnit.SECONDS))
        t.close()
    }

    @Test
    fun `close before the connection opens cancels it, with at most one report and none after`() {
        server.enqueue(MockResponse.Builder().onResponseStart(SocketEffect.Stall).build())
        val t = transport() // the 15 s open timeout: a report sooner than that comes from the cancel
        t.open(listener)
        server.takeRequest(5, TimeUnit.SECONDS) // the upgrade request has reached the server
        t.close()
        val first = reports.poll(3, TimeUnit.SECONDS)
        assertTrue(first == null || first == "failure null", "got $first")
        assertNull(reports.poll(2, TimeUnit.SECONDS), "nothing after")
        assertEquals(0, client.dispatcher.runningCallsCount(), "the call is gone")
    }

    @Test
    fun `engineUrl reads wss and ws addresses`() {
        assertEquals("https://example.invalid/v1/session", engineUrl("wss://example.invalid/v1/session").toString())
        assertEquals("http://example.invalid:8080/v1/session", engineUrl(" ws://example.invalid:8080/v1/session ").toString())
        assertNull(engineUrl(""))
        assertNull(engineUrl("wss://"))
    }

    private companion object {
        const val SHORT_OPEN_MS = 500L
    }
}
