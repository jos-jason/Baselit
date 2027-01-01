package com.babymechanical.baselit

import android.app.Activity
import android.content.ComponentName
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.ImageDecoder
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import androidx.annotation.RequiresApi
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.UUID
import kotlin.concurrent.thread
import kotlin.math.max

/**
 * Opens Android's own photo library for `pickPhotos`. Some phones (Blue's) put
 * their file picker ahead of it, so it is asked for by name.
 */
class MainActivity : FlutterActivity() {
    private var pending: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "baselit/photos")
            .setMethodCallHandler { call, result ->
                if (call.method == "pickPhotos") pickPhotos(result) else result.notImplemented()
            }
    }

    private fun systemPhotoPicker(): ComponentName? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return null
        val pick = Intent(MediaStore.ACTION_PICK_IMAGES).setType("image/*")
        return packageManager.queryIntentActivities(pick, 0)
            .map { it.activityInfo }
            // Android's media module: com.android. or com.google.android.
            .firstOrNull { it.packageName.endsWith(".providers.media.module") }
            ?.let { ComponentName(it.packageName, it.name) }
    }

    /** Null tells the app to fall back to the usual way of asking. */
    private fun pickPhotos(result: MethodChannel.Result) {
        val picker = systemPhotoPicker()
        if (picker == null || Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
            result.success(null)
            return
        }
        if (pending != null) {
            result.error("already_active", "The photo library is already open.", null)
            return
        }
        val intent = Intent(MediaStore.ACTION_PICK_IMAGES)
            .setType("image/*")
            .setComponent(picker)
            .putExtra(MediaStore.EXTRA_PICK_IMAGES_MAX, MediaStore.getPickImagesMaxLimit())
        pending = result
        try {
            startActivityForResult(intent, PICK_PHOTOS)
        } catch (e: Exception) {
            pending = null
            result.success(null)
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != PICK_PHOTOS) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val result = pending ?: return
        pending = null
        val clip = data?.clipData
        val uris = when {
            resultCode != Activity.RESULT_OK -> emptyList()
            clip != null -> (0 until clip.itemCount).map { clip.getItemAt(it).uri }
            else -> listOfNotNull(data?.data)
        }
        thread {
            try {
                val paths = uris.map(::shrunkenCopy)
                runOnUiThread { result.success(paths) }
            } catch (e: Exception) {
                runOnUiThread { result.error("unreadable", e.message, null) }
            }
        }
    }

    /** A JPEG at the size and quality the iPhone app saves, turned upright. */
    @RequiresApi(Build.VERSION_CODES.P)
    private fun shrunkenCopy(uri: Uri): String {
        val source = ImageDecoder.createSource(contentResolver, uri)
        val decoded = ImageDecoder.decodeBitmap(source) { decoder, info, _ ->
            decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
            val longest = max(info.size.width, info.size.height)
            if (longest > MAX_SIZE) {
                val scale = MAX_SIZE.toDouble() / longest
                decoder.setTargetSize(
                    max(1, (info.size.width * scale).toInt()),
                    max(1, (info.size.height * scale).toInt()),
                )
            }
        }
        // JPEG has no transparency, which would otherwise turn black.
        val photo = Bitmap.createBitmap(decoded.width, decoded.height, Bitmap.Config.ARGB_8888)
        Canvas(photo).apply {
            drawColor(Color.WHITE)
            drawBitmap(decoded, 0f, 0f, null)
        }
        val file = File(cacheDir, "picked_${UUID.randomUUID()}.jpg")
        file.outputStream().use { photo.compress(Bitmap.CompressFormat.JPEG, 70, it) }
        return file.path
    }

    private companion object {
        const val PICK_PHOTOS = 7421
        const val MAX_SIZE = 1200
    }
}
