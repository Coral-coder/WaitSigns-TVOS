package com.lightwave.wait.core

import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.Locale

class HttpRequest(
    val method: String,
    val path: String,
    val query: Map<String, String>,
    val headers: Map<String, String>,
    /** Small bodies (settings, commands). */
    var body: ByteArray = ByteArray(0),
    /** Large uploads land here instead of in memory. */
    var bodyFile: File? = null,
)

class HttpResponse(val status: Int, val contentType: String, val body: ByteArray) {
    /** The status line and headers, ready to send ahead of the body. */
    fun head(): ByteArray {
        val reason = when (status) {
            200 -> "OK"
            400 -> "Bad Request"
            401 -> "Unauthorized"
            404 -> "Not Found"
            413 -> "Payload Too Large"
            507 -> "Insufficient Storage"
            else -> "Error"
        }
        val head = "HTTP/1.1 $status $reason\r\n" +
            "Content-Type: $contentType\r\n" +
            "Content-Length: ${body.size}\r\n" +
            "Cache-Control: no-store\r\n" +
            "Connection: close\r\n\r\n"
        return head.toByteArray(Charsets.UTF_8)
    }

    companion object {
        fun json(text: String, status: Int = 200): HttpResponse =
            HttpResponse(status, "application/json", text.toByteArray(Charsets.UTF_8))

        fun json(obj: JSONObject, status: Int = 200): HttpResponse = json(obj.toString(), status)

        fun error(status: Int, message: String): HttpResponse =
            json(JSONObject().put("error", message), status)

        fun html(text: String): HttpResponse =
            HttpResponse(200, "text/html; charset=utf-8", text.toByteArray(Charsets.UTF_8))
    }
}

object HttpParse {
    /** Reads the request line and headers (everything before the blank line). */
    fun head(text: String): HttpRequest? {
        val lines = text.split("\r\n")
        val first = lines[0].split(' ').filter { it.isNotEmpty() }
        if (first.size < 2) return null
        val headers = HashMap<String, String>()
        for (line in lines.drop(1)) {
            val colon = line.indexOf(':')
            if (colon < 0) continue
            headers[line.substring(0, colon).trim().lowercase(Locale.US)] = line.substring(colon + 1).trim()
        }
        val target = first[1].substringBefore('#')
        val q = target.indexOf('?')
        val rawPath = if (q < 0) target else target.substring(0, q)
        val query = HashMap<String, String>()
        if (q >= 0) {
            for (part in target.substring(q + 1).split('&')) {
                if (part.isEmpty()) continue
                val eq = part.indexOf('=')
                val name = percentDecode(if (eq < 0) part else part.substring(0, eq))
                query[name] = if (eq < 0) "" else percentDecode(part.substring(eq + 1))
            }
        }
        return HttpRequest(first[0].uppercase(Locale.US), percentDecode(rawPath), query, headers)
    }

    /** Turns %XX escapes back into text (UTF-8). A plus sign stays a plus sign. */
    fun percentDecode(s: String): String {
        if (s.indexOf('%') < 0) return s
        val bytes = s.toByteArray(Charsets.UTF_8)
        val out = ByteArrayOutputStream(bytes.size)
        val percent = '%'.code.toByte()
        var i = 0
        while (i < bytes.size) {
            val b = bytes[i]
            if (b == percent && i + 2 < bytes.size) {
                val hi = Character.digit(bytes[i + 1].toInt().toChar(), 16)
                val lo = Character.digit(bytes[i + 2].toInt().toChar(), 16)
                if (hi >= 0 && lo >= 0) {
                    out.write(hi * 16 + lo)
                    i += 3
                    continue
                }
            }
            out.write(b.toInt())
            i++
        }
        return String(out.toByteArray(), Charsets.UTF_8)
    }
}
