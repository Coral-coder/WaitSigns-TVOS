package com.lightwave.wait.net

import com.lightwave.wait.core.HttpParse
import com.lightwave.wait.core.HttpRequest
import com.lightwave.wait.core.HttpResponse
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.io.InputStream
import java.net.Inet4Address
import java.net.InetSocketAddress
import java.net.NetworkInterface
import java.net.ServerSocket
import java.net.Socket
import java.util.UUID
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * A small HTTP server on the home network, so a phone can set up the sign and send photos and
 * shows. One exchange per connection: read the request (streaming big uploads to a file), answer,
 * close. The app decides which calls need the 4-digit code.
 */
class ControlServer(
    private val incomingDir: File,
    private val freeSpace: () -> Long?,
    private val handler: (HttpRequest) -> HttpResponse,
) {
    @Volatile var port: Int? = null
        private set
    @Volatile var problem: String? = null
        private set
    /** Called (on a server thread) when the port or the problem changes. */
    var onChange: (() -> Unit)? = null

    @Volatile private var socket: ServerSocket? = null
    @Volatile private var stopped = false
    private var running = false
    private val pool: ExecutorService = Executors.newCachedThreadPool()

    @Synchronized
    fun start() {
        if (running) return
        running = true
        stopped = false
        Thread({ run() }, "control-server").also { it.isDaemon = true }.start()
    }

    @Synchronized
    fun stop() {
        running = false
        stopped = true
        try { socket?.close() } catch (e: Exception) {}
        socket = null
        port = null
    }

    private fun open(wanted: Int): ServerSocket {
        val s = ServerSocket()
        s.reuseAddress = true
        s.bind(InetSocketAddress(wanted))
        return s
    }

    private fun run() {
        while (!stopped) {
            val server = try {
                try { open(PREFERRED_PORT) } catch (e: Exception) { open(0) } // 8080 taken: any free port
            } catch (e: Exception) {
                problem = "Phone control couldn't start: ${e.message ?: e.javaClass.simpleName}"
                onChange?.invoke()
                sleep(5000)
                continue
            }
            socket = server
            port = server.localPort
            problem = null
            onChange?.invoke()
            try {
                while (!stopped) {
                    val client = server.accept()
                    pool.execute { serve(client) }
                }
            } catch (e: Exception) {
                if (!stopped) {
                    problem = "Phone control stopped: ${e.message ?: e.javaClass.simpleName}"
                }
            }
            try { server.close() } catch (e: Exception) {}
            socket = null
            port = null
            if (!stopped) {
                onChange?.invoke()
                sleep(5000)
            }
        }
    }

    private fun sleep(ms: Long) {
        try { Thread.sleep(ms) } catch (e: InterruptedException) {}
    }

    private fun serve(client: Socket) {
        var pending: File? = null
        try {
            client.soTimeout = 60_000
            val input = client.getInputStream()
            val out = client.getOutputStream()

            fun respond(r: HttpResponse) {
                pending?.delete()
                pending = null
                out.write(r.head())
                out.write(r.body)
                out.flush()
            }

            // Head: everything up to the blank line.
            val buffer = ByteArrayOutputStream()
            val chunk = ByteArray(64 * 1024)
            var headEnd = -1
            while (headEnd < 0) {
                val n = input.read(chunk)
                if (n < 0) break
                val from = maxOf(0, buffer.size() - 3)
                buffer.write(chunk, 0, n)
                headEnd = indexOfBlankLine(buffer.toByteArray(), from)
                if (headEnd < 0 && buffer.size() > MAX_HEADER) break
            }
            if (headEnd < 0) {
                respond(HttpResponse.error(400, "Bad request"))
                return
            }
            val all = buffer.toByteArray()
            val req = HttpParse.head(String(all, 0, headEnd, Charsets.UTF_8))
            if (req == null) {
                respond(HttpResponse.error(400, "Bad request"))
                return
            }
            val length = (req.headers["content-length"] ?: "0").trim().toLongOrNull() ?: 0L
            if (length < 0 || length > MAX_UPLOAD) {
                respond(HttpResponse.error(413, "Too large"))
                return
            }
            if (length > 0 && req.headers["expect"]?.lowercase() == "100-continue") {
                out.write("HTTP/1.1 100 Continue\r\n\r\n".toByteArray(Charsets.UTF_8))
                out.flush()
            }
            val restStart = headEnd + 4
            val restLen = minOf((all.size - restStart).toLong(), length).toInt()
            var remaining = length - restLen

            if (req.path.startsWith("/api/upload")) {
                val free = freeSpace()
                if (free != null && free < length + 200L * 1024 * 1024) {
                    respond(HttpResponse.error(507, "Not enough space on the TV"))
                    return
                }
                incomingDir.mkdirs()
                val file = File(incomingDir, UUID.randomUUID().toString())
                pending = file
                val sink = try { FileOutputStream(file) } catch (e: Exception) {
                    respond(HttpResponse.error(500, "Couldn't save the upload"))
                    return
                }
                sink.use { fo ->
                    if (restLen > 0) fo.write(all, restStart, restLen)
                    val big = ByteArray(256 * 1024)
                    while (remaining > 0) {
                        val n = input.read(big, 0, minOf(big.size.toLong(), remaining).toInt())
                        if (n < 0) break
                        fo.write(big, 0, n)
                        remaining -= n
                    }
                }
                if (remaining > 0) {
                    respond(HttpResponse.error(400, "Upload cut off"))
                    return
                }
                req.bodyFile = file
                pending = null // the handler owns the file now
            } else {
                if (length > MAX_MEMORY_BODY) {
                    respond(HttpResponse.error(413, "Too large"))
                    return
                }
                val body = ByteArrayOutputStream()
                if (restLen > 0) body.write(all, restStart, restLen)
                remaining = readInto(input, body, remaining)
                if (remaining > 0) {
                    respond(HttpResponse.error(400, "Upload cut off"))
                    return
                }
                req.body = body.toByteArray()
            }

            val response = try {
                handler(req)
            } catch (e: Exception) {
                HttpResponse.error(500, "Something went wrong on the TV")
            }
            respond(response)
        } catch (e: Exception) {
            // The phone went away mid-exchange; nothing to answer.
        } finally {
            pending?.delete()
            try { client.shutdownOutput() } catch (e: Exception) {}
            try { client.close() } catch (e: Exception) {}
        }
    }

    private fun readInto(input: InputStream, sink: ByteArrayOutputStream, wanted: Long): Long {
        var remaining = wanted
        val buf = ByteArray(64 * 1024)
        while (remaining > 0) {
            val n = input.read(buf, 0, minOf(buf.size.toLong(), remaining).toInt())
            if (n < 0) break
            sink.write(buf, 0, n)
            remaining -= n
        }
        return remaining
    }

    private fun indexOfBlankLine(data: ByteArray, from: Int): Int {
        var i = from
        while (i + 3 < data.size) {
            if (data[i] == CR && data[i + 1] == LF && data[i + 2] == CR && data[i + 3] == LF) return i
            i++
        }
        return -1
    }

    companion object {
        const val PREFERRED_PORT = 8080
        const val MAX_HEADER = 32 * 1024
        const val MAX_MEMORY_BODY = 2L * 1024 * 1024
        const val MAX_UPLOAD = 20L * 1024 * 1024 * 1024
        private const val CR = '\r'.code.toByte()
        private const val LF = '\n'.code.toByte()

        /** IPv4 addresses on Wi-Fi/Ethernet, most likely LAN address first. */
        fun lanAddresses(): List<String> {
            val found = ArrayList<Pair<String, String>>()
            try {
                val interfaces = NetworkInterface.getNetworkInterfaces() ?: return emptyList()
                for (nif in interfaces) {
                    try {
                        if (!nif.isUp || nif.isLoopback) continue
                    } catch (e: Exception) {
                        continue
                    }
                    for (addr in nif.inetAddresses) {
                        if (addr is Inet4Address && !addr.isLoopbackAddress) {
                            found.add(Pair(nif.name ?: "", addr.hostAddress ?: continue))
                        }
                    }
                }
            } catch (e: Exception) {
                return emptyList()
            }
            fun rank(name: String) = if (name.startsWith("wlan") || name.startsWith("eth") || name.startsWith("en")) 0 else 1
            return found.sortedWith(compareBy({ rank(it.first) }, { it.first })).map { it.second }
        }
    }
}
