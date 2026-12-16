package com.lightwave.wait.core

import kotlin.math.PI
import kotlin.math.floor
import kotlin.math.ln
import kotlin.math.pow
import kotlin.math.tan

/** Web Mercator maths for the park map: which map tiles to draw and where each ride's pin goes. */
object MapMath {
    const val TILE = 256
    const val MAX_ZOOM = 19

    /** 0..1 across the world, west to east. */
    fun normX(lon: Double): Double = (lon + 180.0) / 360.0

    /** 0..1 down the world, north to south. */
    fun normY(lat: Double): Double {
        val clamped = lat.coerceIn(-85.05112878, 85.05112878)
        return 0.5 - ln(tan(PI / 4 + clamped * PI / 360)) / (2 * PI)
    }

    class Rect(val x0: Double, val y0: Double, val x1: Double, val y1: Double) {
        val width get() = x1 - x0
        val height get() = y1 - y0
    }

    /** The box around every point, grown by a tenth on each side so pins don't sit on the edge. */
    fun bounds(points: List<GeoPoint>): Rect? {
        if (points.isEmpty()) return null
        var x0 = Double.MAX_VALUE
        var y0 = Double.MAX_VALUE
        var x1 = -Double.MAX_VALUE
        var y1 = -Double.MAX_VALUE
        for (p in points) {
            val x = normX(p.longitude)
            val y = normY(p.latitude)
            if (x < x0) x0 = x
            if (x > x1) x1 = x
            if (y < y0) y0 = y
            if (y > y1) y1 = y
        }
        val least = 150.0 / 268_435_456.0
        val dx = maxOf((x1 - x0) * 0.1, least)
        val dy = maxOf((y1 - y0) * 0.1, least)
        return Rect(x0 - dx, y0 - dy, x1 + dx, y1 + dy)
    }

    /**
     * How a box is shown in a view: the tile zoom to fetch, how much those tiles are stretched,
     * and the world pixel (at that zoom) in the view's top-left corner.
     */
    class Fit(val zoom: Int, val scale: Double, val left: Double, val top: Double) {
        private val world get() = TILE * 2.0.pow(zoom)
        fun screenX(lon: Double): Double = (normX(lon) * world - left) * scale
        fun screenY(lat: Double): Double = (normY(lat) * world - top) * scale
    }

    fun fit(rect: Rect, width: Double, height: Double): Fit {
        val perWorld = minOf(width / rect.width, height / rect.height) // view pixels per whole world
        val zoomF = ln(perWorld / TILE) / ln(2.0)
        val zoom = floor(zoomF + 0.5).toInt().coerceIn(0, MAX_ZOOM)
        val scale = 2.0.pow(zoomF - zoom)
        val world = TILE * 2.0.pow(zoom)
        val cx = (rect.x0 + rect.x1) / 2 * world
        val cy = (rect.y0 + rect.y1) / 2 * world
        return Fit(zoom, scale, cx - width / (2 * scale), cy - height / (2 * scale))
    }

    class TileSpot(val zoom: Int, val x: Int, val y: Int, val left: Double, val top: Double, val size: Double)

    /** Every tile that shows in the view, with where it is drawn. */
    fun tiles(fit: Fit, width: Double, height: Double): List<TileSpot> {
        val count = 1 shl fit.zoom
        val firstX = floor(fit.left / TILE).toInt()
        val lastX = floor((fit.left + width / fit.scale) / TILE).toInt()
        val firstY = floor(fit.top / TILE).toInt()
        val lastY = floor((fit.top + height / fit.scale) / TILE).toInt()
        val out = ArrayList<TileSpot>()
        for (ty in firstY..lastY) {
            if (ty < 0 || ty >= count) continue
            for (tx in firstX..lastX) {
                val wrapped = Math.floorMod(tx, count)
                out.add(
                    TileSpot(
                        fit.zoom, wrapped, ty,
                        (tx * TILE - fit.left) * fit.scale,
                        (ty * TILE - fit.top) * fit.scale,
                        TILE * fit.scale,
                    )
                )
            }
        }
        return out
    }
}
